import AppKit
import Testing
import TamuCore
import WebKit
@testable import TamuCode

@Suite struct PreviewAddressTests {
    /// A folder with a page in it, and a second folder outside it
    private struct Site {
        let dir = try! TempDir()
        let outside = try! TempDir()
        let page: URL
        let location: DocumentLocation

        init() throws {
            page = try dir.file("site/index.html", "<p>page</p>")
            try dir.file("site/style.css", "p{}")
            try dir.file("shared/logo.png", "png")
            try outside.file("secret.txt", "secret")
            var access = FileAccess()
            access.selectFolder(dir.url)
            location = access.open(page)
        }

        func target(_ reference: String) -> PreviewAddress.Target {
            // As the web view resolves a reference in the page
            let url = URL(string: reference, relativeTo: PreviewAddress.documentURL(for: location))!.absoluteURL
            return PreviewAddress.target(of: url, for: location)
        }
    }

    @Test func theDocumentsAddressMirrorsItsPlaceInTheFolder() throws {
        let site = try Site()
        let url = PreviewAddress.documentURL(for: site.location)
        #expect(url.absoluteString == "tamu-preview://document/site/index.html")
        #expect(PreviewAddress.target(of: url, for: site.location) == .document)
    }

    @Test func namesThatNeedEncodingStillLeadBackToTheDocument() throws {
        let dir = try TempDir()
        var access = FileAccess()
        access.selectFolder(dir.url)
        let location = access.open(try dir.file("メモ 1/read me#1?.md", "# x"))
        let url = PreviewAddress.documentURL(for: location)
        #expect(url.scheme == "tamu-preview")
        #expect(url.fragment == nil && url.query == nil)
        #expect(PreviewAddress.target(of: url, for: location) == .document)
    }

    @Test func filesInTheOpenedFolderMayBeRead() throws {
        let site = try Site()
        #expect(site.target("style.css") == .file(site.dir.path("site/style.css")))
        #expect(site.target("../shared/logo.png") == .file(site.dir.path("shared/logo.png")))
        #expect(site.target("/shared/logo.png") == .file(site.dir.path("shared/logo.png")))
        #expect(site.target("style.css?v=2#top") == .file(site.dir.path("site/style.css")))
    }

    @Test func nothingOutsideTheOpenedFolderMayBeRead() throws {
        let site = try Site()
        // The web view folds ".." at the top of an address away; an address that still carries them is refused too
        #expect(site.target("../../../../etc/hosts") != .file(URL(fileURLWithPath: "/etc/hosts")))
        let raw = URL(string: "tamu-preview://document/site/%2E%2E/%2E%2E/%2E%2E/etc/hosts")!
        #expect(PreviewAddress.target(of: raw, for: site.location) == .refused)

        // A link in the folder that leads out of it
        try site.dir.link("site/leak.txt", to: site.outside.path("secret.txt").path)
        #expect(site.target("leak.txt") == .refused)
        try site.dir.link("site/out", to: site.outside.url.path)
        #expect(site.target("out/secret.txt") == .refused)
        // A link that stays inside is read where it leads
        try site.dir.link("site/alias.css", to: "style.css")
        #expect(site.target("alias.css") == .file(site.dir.path("site/style.css")))
    }

    @Test func aFileOpenedOnItsOwnMayReadTheFolderItIsInAndNothingAbove() throws {
        let dir = try TempDir()
        let page = try dir.file("site/index.html", "<p>page</p>")
        try dir.file("site/style.css", "p{}")
        try dir.file("site/img/logo.png", "png")
        try dir.file("above.css", "p{}")
        var access = FileAccess()
        let location = access.open(page)
        let url = PreviewAddress.documentURL(for: location)
        func target(_ reference: String) -> PreviewAddress.Target {
            PreviewAddress.target(of: URL(string: reference, relativeTo: url)!.absoluteURL, for: location)
        }
        #expect(url.absoluteString == "tamu-preview://document/index.html")
        #expect(PreviewAddress.target(of: url, for: location) == .document)
        #expect(target("style.css") == .file(dir.path("site/style.css")))
        #expect(target("img/logo.png") == .file(dir.path("site/img/logo.png")))
        // The file above the folder is out of reach, whether the address is folded first (as the web view
        // does with "../" at the top) or still carries the dots
        #expect(target("../above.css") != .file(dir.path("above.css")))
        let raw = URL(string: "tamu-preview://document/%2E%2E/above.css")!
        #expect(PreviewAddress.target(of: raw, for: location) == .refused)
    }

    @Test func otherAddressesAreRefused() throws {
        let site = try Site()
        for address in ["file:///etc/hosts", "https://example.com/site/index.html", "tamu-preview://elsewhere/site/index.html",
                        "tamu-preview://document/", "tamu-preview://document"] {
            #expect(PreviewAddress.target(of: URL(string: address)!, for: site.location) == .refused, "\(address)")
        }
    }

    @Test func aLinkToAHeadingStaysOnThePage() {
        let page = URL(string: "tamu-preview://document/site/index.html")!
        #expect(PreviewAddress.isSamePage(URL(string: "tamu-preview://document/site/index.html#top")!, page))
        #expect(PreviewAddress.isSamePage(page, page))
        #expect(!PreviewAddress.isSamePage(URL(string: "tamu-preview://document/site/other.html")!, page))
        #expect(!PreviewAddress.isSamePage(URL(string: "tamu-preview://document/site/index.html?x=1")!, page))
    }
}

@Suite struct WebPreviewPolicyTests {
    private let page = URL(string: "tamu-preview://document/site/index.html")!
    private let web = URL(string: "https://example.com/a")!

    @Test func scriptsFollowTheSettingAndTheButton() {
        func scripts(_ setting: PreviewScripts, allowed: Bool, kind: ViewerKind = .html) -> Bool {
            WebPreviewPolicy(kind: kind, scripts: setting, allowedForThisPreview: allowed, network: false).scripts
        }
        #expect(!scripts(.ask, allowed: false))
        #expect(scripts(.ask, allowed: true))
        #expect(scripts(.always, allowed: false))
        #expect(!scripts(.never, allowed: true))
        // A Markdown preview is made by the app and has no scripts to run
        #expect(!scripts(.always, allowed: true, kind: .markdown))

        #expect(WebPreviewPolicy.offersScriptButton(kind: .html, scripts: .ask))
        #expect(!WebPreviewPolicy.offersScriptButton(kind: .html, scripts: .always))
        #expect(!WebPreviewPolicy.offersScriptButton(kind: .html, scripts: .never))
        #expect(!WebPreviewPolicy.offersScriptButton(kind: .markdown, scripts: .ask))
    }

    @Test func theNetworkFollowsItsSettingAlone() {
        #expect(!WebPreviewPolicy(kind: .html, scripts: .always, allowedForThisPreview: true, network: false).network)
        #expect(WebPreviewPolicy(kind: .markdown, scripts: .never, allowedForThisPreview: false, network: true).network)
    }

    @Test func thePreviewNeverLeavesItsDocument() {
        for policy in [WebPreviewPolicy(scripts: false, network: false), WebPreviewPolicy(scripts: true, network: true)] {
            func go(_ address: String, main: Bool = true, click: Bool = false) -> WebPreviewPolicy.Navigation {
                policy.navigation(to: URL(string: address)!, document: page, isMainFrame: main, isLinkClick: click)
            }
            #expect(go("tamu-preview://document/site/index.html") == .allow) // the load itself
            #expect(go("tamu-preview://document/site/index.html#top", click: true) == .allow)
            #expect(go("tamu-preview://document/site/other.html", click: true) == .cancel)
            #expect(go("https://example.com/a") == .cancel) // a redirect, a script, a form
            #expect(go("file:///etc/hosts", click: true) == .cancel)
            #expect(go("javascript:alert(1)", click: true) == .cancel)
            // A frame in the page may show another file of the folder
            #expect(go("tamu-preview://document/site/part.html", main: false) == .allow)
            #expect(go("about:blank", main: false) == .allow)
            #expect(go("file:///etc/hosts", main: false) == .cancel)
        }
    }

    @Test func aClickedLinkToTheWebOpensTheBrowser() {
        func click(scripts: Bool, network: Bool) -> WebPreviewPolicy.Navigation {
            WebPreviewPolicy(scripts: scripts, network: network).navigation(to: web, document: page, isMainFrame: true, isLinkClick: true)
        }
        #expect(click(scripts: false, network: false) == .openInBrowser)
        #expect(click(scripts: false, network: true) == .openInBrowser)
        #expect(click(scripts: true, network: true) == .openInBrowser)
        // A script can click links; with the network closed, its clicks must lead nowhere
        #expect(click(scripts: true, network: false) == .cancel)
        let mail = WebPreviewPolicy(scripts: false, network: false)
            .navigation(to: URL(string: "mailto:a@example.com")!, document: page, isMainFrame: true, isLinkClick: true)
        #expect(mail == .openInBrowser)
    }

    @Test func framesReachTheWebOnlyWhenTheNetworkIsAllowed() {
        func frame(network: Bool) -> WebPreviewPolicy.Navigation {
            WebPreviewPolicy(scripts: false, network: network).navigation(to: web, document: page, isMainFrame: false, isLinkClick: false)
        }
        #expect(frame(network: false) == .cancel)
        #expect(frame(network: true) == .allow)
    }

    @Test func theBlockingRulesAreWellFormedAndCoverTheNetworkSchemes() throws {
        let rules = try JSONSerialization.jsonObject(with: Data(WebPreviewPolicy.networkBlockingRules.utf8)) as? [[String: Any]]
        let filters = try #require(rules).compactMap { ($0["trigger"] as? [String: Any])?["url-filter"] as? String }
        #expect(filters == ["^https?://", "^wss?://"])
        let actions = try #require(rules).map { ($0["action"] as? [String: Any])?["type"] as? String }
        #expect(actions == ["block", "block"])
    }
}

@MainActor
@Suite struct PreviewSettingsTests {
    /// The system's own strings (the Window menu and the like) follow `AppleLanguages` in the app's settings
    @Test func aChosenLanguageIsPinnedForTheSystemsStrings() throws {
        let scratch = try ScratchDefaults()
        func pinned() -> [String]? { scratch.defaults.persistentDomain(forName: scratch.name)?["AppleLanguages"] as? [String] }

        // Nothing chosen: the language is the one handed in, and the system's list is left alone
        let fresh = AppSettings(defaults: scratch.defaults, fallbackLanguage: .ja)
        #expect(fresh.language == .ja)
        #expect(pinned() == nil)
        #expect(scratch.defaults.string(forKey: "language") == nil)

        fresh.language = .en
        #expect(pinned() == ["en"])
        // The choice wins over the system's language from then on
        #expect(AppSettings(defaults: scratch.defaults, fallbackLanguage: .ja).language == .en)

        // A choice made before the app pinned it is pinned at launch
        scratch.defaults.removeObject(forKey: "AppleLanguages")
        scratch.defaults.set("ja", forKey: "language")
        _ = AppSettings(defaults: scratch.defaults)
        #expect(pinned() == ["ja"])
    }

    @Test func theAppearanceFollowsTheSystemUntilChosen() throws {
        let scratch = try ScratchDefaults()
        let settings = AppSettings(defaults: scratch.defaults)
        #expect(settings.appearance == .system)
        settings.appearance = .dark
        #expect(AppSettings(defaults: scratch.defaults).appearance == .dark)
    }
}

/// These load real pages in a web view (a helper process starts), so they look again and again (see `poll`)
@MainActor
@Suite struct WebViewerTests {
    private static let page = """
        <!doctype html><html><head><meta charset="utf-8"><title>memory</title>
        <link rel="stylesheet" href="style.css"><link rel="stylesheet" href="leak.css"></head><body>
        <h1 id="h">MEMORY</h1><p id="js">no-script</p>
        <script>document.getElementById('js').textContent = 'script-ran'</script>
        </body></html>
        """
    private static let probe = """
        (function(){var h=document.getElementById('h'),j=document.getElementById('js');
        return h&&j ? [document.readyState,h.textContent,getComputedStyle(h).color,j.textContent].join('|') : 'none'})()
        """

    /// Polls the page until it reports `expected`
    private func wait(_ viewer: WebViewer, for expected: String) async throws {
        try await wait(viewer, asking: Self.probe, for: expected)
    }

    /// Asks the page until it answers `expected`
    private func wait(_ viewer: WebViewer, asking script: String, for expected: String) async throws {
        var last: String?
        let isAnswered = try await poll(every: .milliseconds(50), looks: 400) {
            last = await viewer.evaluate(script)
            return last == expected
        }
        if !isAnswered { Issue.record("the page never answered \(expected); last: \(last ?? "nil")") }
    }

    private func waitUntilInPlace(_ viewer: WebViewer) async throws {
        try #require(try await poll(every: .milliseconds(20), looks: 1000) { viewer.isInPlace })
    }

    private func viewer(_ dir: TempDir, _ outside: TempDir) throws -> WebViewer {
        try dir.file("site/style.css", "h1 { color: rgb(0, 128, 0); }")
        // A stylesheet outside the folder, reached through a link inside it: must not be read
        try outside.file("leak.css", "h1 { color: rgb(255, 0, 0) !important; }")
        try dir.link("site/leak.css", to: outside.path("leak.css").path)
        var access = FileAccess()
        access.selectFolder(dir.url)
        let location = access.open(try dir.file("site/index.html", "<h1 id=\"h\">DISK</h1><p id=\"js\">disk</p>"))
        let rules = WKContentRuleListStore(url: try dir.folder("rules"))
        return WebViewer(location: location, blocker: NetworkBlocker(store: rules))
    }

    @Test func thePageIsTheEditorsTextAndStaticByDefault() async throws {
        let dir = try TempDir(), outside = try TempDir()
        let viewer = try viewer(dir, outside)
        defer { viewer.close() }
        viewer.show(.page(html: Self.page), language: .en)
        // The text from the editor, not the file; the stylesheet next to it; no script; nothing from outside
        try await wait(viewer, for: "complete|MEMORY|rgb(0, 128, 0)|no-script")
    }

    /// Opened from Finder, without a folder: the page still shows with the stylesheet next to it
    @Test func aPageOpenedOnItsOwnShowsWithTheFilesNextToIt() async throws {
        let dir = try TempDir(), outside = try TempDir()
        try dir.file("site/style.css", "h1 { color: rgb(0, 128, 0); }")
        try outside.file("leak.css", "h1 { color: rgb(255, 0, 0) !important; }")
        try dir.link("site/leak.css", to: outside.path("leak.css").path)
        var access = FileAccess()
        let location = access.open(try dir.file("site/index.html", "<h1 id=\"h\">DISK</h1><p id=\"js\">disk</p>"))
        #expect(location.readableFolder == nil)
        let viewer = WebViewer(location: location, blocker: NetworkBlocker(store: WKContentRuleListStore(url: try dir.folder("rules"))))
        defer { viewer.close() }
        viewer.show(.page(html: Self.page), language: .en)
        try await wait(viewer, for: "complete|MEMORY|rgb(0, 128, 0)|no-script")
    }

    /// The address of a Markdown file ends in ".md"; what is served under it is still a web page
    @Test func aMarkdownFileIsShownAsItsConvertedPage() async throws {
        let dir = try TempDir()
        var access = FileAccess()
        access.selectFolder(dir.url)
        let location = access.open(try dir.file("docs/notes.md", "# On disk\n"))
        let viewer = WebViewer(location: location, blocker: NetworkBlocker(store: WKContentRuleListStore(url: try dir.folder("rules"))))
        defer { viewer.close() }
        viewer.show(.page(html: MarkdownHTML.page("# In the editor\n\n<script>document.title = 'ran'</script>\n")), language: .en)

        let probe = "(function(){var h=document.querySelector('h1');return h ? h.textContent+'|'+document.title+'|'+document.contentType : 'none'})()"
        try await wait(viewer, asking: probe, for: "In the editor||text/html")
    }

    @Test func scriptsRunOnceAllowedAndThePageFollowsNewText() async throws {
        let dir = try TempDir(), outside = try TempDir()
        let viewer = try viewer(dir, outside)
        defer { viewer.close() }
        viewer.show(.page(html: Self.page), language: .en)
        try await wait(viewer, for: "complete|MEMORY|rgb(0, 128, 0)|no-script")

        viewer.setPolicy(WebPreviewPolicy(scripts: true, network: false))
        try await wait(viewer, for: "complete|MEMORY|rgb(0, 128, 0)|script-ran")
        viewer.setPolicy(WebPreviewPolicy(scripts: false, network: false))
        try await wait(viewer, for: "complete|MEMORY|rgb(0, 128, 0)|no-script")

        viewer.show(.page(html: Self.page.replacingOccurrences(of: "MEMORY", with: "EDITED")), language: .en)
        try await wait(viewer, for: "complete|EDITED|rgb(0, 128, 0)|no-script")
    }

    /// Shown for the first time, a page is where it went by itself
    @Test func aPageThatScrollsItselfIsLeftThere() async throws {
        let dir = try TempDir(), outside = try TempDir()
        let viewer = try viewer(dir, outside)
        defer { viewer.close() }
        viewer.setPolicy(WebPreviewPolicy(scripts: true, network: false))
        let tall = Self.page.replacingOccurrences(of: "<script>", with: "<div style=\"height: 5000px\"></div><script>window.scrollTo(0, 1200);")
        viewer.show(.page(html: tall), language: .en)
        let probe = "document.readyState + '|' + Math.round(window.scrollY)"
        try await wait(viewer, asking: probe, for: "complete|1200")
        // The app sees to the place of the page only after that
        try await waitUntilInPlace(viewer)
        try await wait(viewer, asking: probe, for: "complete|1200")
    }

    /// A page can load itself again, which WebKit sees to: it does not go back to where the app last brought it
    @Test func aPageThatLoadsItselfAgainStaysWhereItIs() async throws {
        let dir = try TempDir(), outside = try TempDir()
        let viewer = try viewer(dir, outside)
        defer { viewer.close() }
        viewer.show(.page(html: "<!doctype html><body><p style=\"height: 5000px\">tall</p></body>"), language: .en)
        let probe = "[document.readyState, document.body.textContent, window.wasHere, Math.round(window.scrollY)].join('|')"
        try await wait(viewer, asking: probe, for: "complete|tall||0")
        try await waitUntilInPlace(viewer)
        _ = await viewer.evaluate("window.wasHere = 1; window.scrollTo(0, 1200); ''")
        try await wait(viewer, asking: probe, for: "complete|tall|1|1200")
        _ = await viewer.evaluate("location.reload(); ''")
        try await wait(viewer, asking: probe, for: "complete|tall||1200")
        try await Task.sleep(for: .milliseconds(200))
        try await wait(viewer, asking: probe, for: "complete|tall||1200")
    }

    /// A page that got shorter stays where that left it: it does not run after its end while it grows again
    @Test func aPageThatGotShorterStaysWhereItIs() async throws {
        let dir = try TempDir(), outside = try TempDir()
        let viewer = try viewer(dir, outside)
        defer { viewer.close() }
        let probe = "[document.readyState, document.getElementById('js').textContent, Math.round(window.scrollY)].join('|')"
        func show(_ height: Int, at place: Int) async throws {
            let page = "<!doctype html><body style=\"margin: 0\"><p id=\"js\" style=\"margin: 0; height: \(height)px\">\(height)</p></body>"
            viewer.show(.page(html: page), language: .en)
            try await wait(viewer, asking: probe, for: "complete|\(height)|\(place)")
            try await waitUntilInPlace(viewer)
        }
        try await show(5000, at: 0)
        _ = await viewer.evaluate("window.scrollTo(0, 2500); ''")
        try await show(1600, at: 1000) // the web view is 600 high
        try await show(2000, at: 1000)
        try await show(5000, at: 1000)
    }

    /// Stands between the web view and the viewer, and has something happen when the next page has been asked for and is
    /// not there yet
    @MainActor private final class Between: NSObject, WKNavigationDelegate {
        private let viewer: WebViewer
        var atNextLoad: ((WKWebView) -> Void)?

        init(_ viewer: WebViewer) { self.viewer = viewer }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, preferences: WKWebpagePreferences,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
            let happens = atNextLoad
            atNextLoad = nil
            happens?(webView)
            viewer.webView(webView, decidePolicyFor: action, preferences: preferences, decisionHandler: decisionHandler)
        }
        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { viewer.webView(webView, didCommit: navigation) }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { viewer.webView(webView, didFinish: navigation) }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { viewer.webViewWebContentProcessDidTerminate(webView) }
    }

    /// WebKit can report the end of a load when the next one has been asked for already. It says nothing about the page
    /// that comes, which is brought to its place all the same.
    @Test func aPageKeepsItsPlaceWhenTheOneBeforeItEndsLate() async throws {
        let dir = try TempDir(), outside = try TempDir()
        let viewer = try viewer(dir, outside)
        defer { viewer.close() }
        let between = Between(viewer)
        try #require(viewer.view as? WKWebView).navigationDelegate = between
        func show(_ name: String) {
            viewer.show(.page(html: "<!doctype html><body><p style=\"height: 5000px\">\(name)</p></body>"), language: .en)
        }
        let probe = "[document.readyState, document.body.textContent, Math.round(window.scrollY)].join('|')"
        show("first")
        try await wait(viewer, asking: probe, for: "complete|first|0")
        try await waitUntilInPlace(viewer)
        _ = await viewer.evaluate("window.scrollTo(0, 2500); ''")
        between.atNextLoad = { [viewer] in viewer.webView($0, didFinish: nil) }
        show("second")
        try await wait(viewer, asking: probe, for: "complete|second|2500")
        #expect(between.atNextLoad == nil)
        try await waitUntilInPlace(viewer)
        // Nor is the place forgotten afterwards
        show("third")
        try await wait(viewer, asking: probe, for: "complete|third|2500")
    }

    /// The process behind a page can go away for reasons of its own, also before the page is there
    @Test(arguments: [false, true]) func aPageWhoseProcessIsGoneComesBackToItsPlace(whileItIsLoaded: Bool) async throws {
        let dir = try TempDir(), outside = try TempDir()
        let viewer = try viewer(dir, outside)
        defer { viewer.close() }
        let page = try #require(viewer.view as? WKWebView), between = Between(viewer)
        page.navigationDelegate = between
        func show(_ name: String) {
            viewer.show(.page(html: "<!doctype html><body><p style=\"height: 5000px\">\(name)</p></body>"), language: .en)
        }
        let probe = "[document.readyState, document.body.textContent, Math.round(window.scrollY)].join('|')"
        show("first")
        try await wait(viewer, asking: probe, for: "complete|first|0")
        try await waitUntilInPlace(viewer)
        _ = await viewer.evaluate("window.scrollTo(0, 2500); ''")
        if whileItIsLoaded { between.atNextLoad = { page in #expect(throws: Never.self) { try killProcess(of: page) } } }
        show("second")
        if !whileItIsLoaded {
            try await wait(viewer, asking: probe, for: "complete|second|2500")
            try await waitUntilInPlace(viewer)
            try killProcess(of: page)
        }
        try await wait(viewer, asking: probe, for: "complete|second|2500")
        try await waitUntilInPlace(viewer)
        show("third")
        try await wait(viewer, asking: probe, for: "complete|third|2500")
    }

    /// A page that takes its process down with it is not loaded for ever
    @Test func aPageIsBroughtBackOnceForEachText() async throws {
        let dir = try TempDir(), outside = try TempDir()
        let viewer = try viewer(dir, outside)
        defer { viewer.close() }
        let page = try #require(viewer.view as? WKWebView)
        func show(_ name: String) { viewer.show(.page(html: "<!doctype html><body>\(name)</body>"), language: .en) }
        show("first")
        try await wait(viewer, asking: "document.body.textContent", for: "first")
        try await waitUntilInPlace(viewer)
        viewer.webViewWebContentProcessDidTerminate(page)
        #expect(!viewer.isInPlace)
        try await waitUntilInPlace(viewer)
        viewer.webViewWebContentProcessDidTerminate(page)
        #expect(viewer.isInPlace) // nothing is loaded
        show("second")
        try await wait(viewer, asking: "document.body.textContent", for: "second")
        try await waitUntilInPlace(viewer)
        viewer.webViewWebContentProcessDidTerminate(page)
        #expect(!viewer.isInPlace)
    }

    /// The rules that keep a preview off the network are about addresses that are loaded. A peer connection and
    /// WebTransport load none: a script could send what it has read to any host with them. A frame and a worker have a
    /// copy of everything that is their own.
    @Test func aScriptHasNoWayAroundTheRules() async throws {
        let dir = try TempDir(), outside = try TempDir()
        let viewer = try viewer(dir, outside)
        defer { viewer.close() }
        viewer.setPolicy(WebPreviewPolicy(scripts: true, network: false))
        let script = """
            const names = "[typeof RTCPeerConnection, typeof WebTransport, typeof fetch].join(' ')", said = document.getElementById('js');
            const frame = document.createElement('iframe'); document.body.append(frame);
            const worker = new Worker(URL.createObjectURL(new Blob(['postMessage(' + names + ')'])));
            worker.onmessage = (answer) => { said.textContent = [eval(names), frame.contentWindow.eval(names), answer.data].join('|') };
            """
        viewer.show(.page(html: "<!doctype html><body><p id=\"js\">none</p><script>\(script)</script></body>"), language: .en)
        let expected = Array(repeating: "undefined undefined function", count: 3).joined(separator: "|")
        try await wait(viewer, asking: "document.getElementById('js').textContent", for: expected)
    }

    /// A preview that was closed runs nothing. Its page is gone, not only out of sight: a script that was
    /// allowed must not go on after the preview was thrown away.
    @Test func aClosedPreviewRunsNothing() async throws {
        let dir = try TempDir(), outside = try TempDir()
        let viewer = try viewer(dir, outside)
        let ticking = Self.page.replacingOccurrences(
            of: "<script>", with: "<script>window.ticks = 0; setInterval(function () { window.ticks += 1 }, 10);")
        viewer.show(.page(html: ticking), language: .en)
        viewer.setPolicy(WebPreviewPolicy(scripts: true, network: false))
        try await wait(viewer, for: "complete|MEMORY|rgb(0, 128, 0)|script-ran")
        try await wait(viewer, asking: "typeof window.ticks", for: "number")

        viewer.close()
        try await wait(viewer, asking: "typeof window.ticks", for: "undefined")
    }

    /// The rules that keep a page off the network could not be made, so a page is loaded only while the
    /// network is allowed. When that is taken back, the page that was loaded with it must not stay.
    @Test func aPageLoadedWithTheNetworkOpenGoesWhenItIsClosedAndTheRulesAreMissing() async throws {
        let dir = try TempDir()
        var access = FileAccess()
        access.selectFolder(dir.url)
        let location = access.open(try dir.file("site/index.html", "<h1 id=\"h\">DISK</h1>"))
        // A store that can keep nothing: its place is a file
        let blocker = NetworkBlocker(store: WKContentRuleListStore(url: try dir.file("not-a-folder", "x")))
        #expect(await blocker.rules() == nil)
        let viewer = WebViewer(location: location, blocker: blocker)
        defer { viewer.close() }
        let probe = "document.getElementById('h') ? 'page' : 'gone'"

        viewer.setPolicy(WebPreviewPolicy(scripts: false, network: true))
        viewer.show(.page(html: Self.page), language: .en)
        try await wait(viewer, asking: probe, for: "page")
        viewer.setPolicy(WebPreviewPolicy(scripts: false, network: false))
        try await wait(viewer, asking: probe, for: "gone")
    }

    @Test func aClickedLinkGoesToTheBrowserAndThePageStays() async throws {
        let dir = try TempDir(), outside = try TempDir()
        let viewer = try viewer(dir, outside)
        defer { viewer.close() }
        var opened: [URL] = []
        viewer.openInBrowser = { opened.append($0) }
        // An address on this machine where nothing listens: the test must not reach out to the network
        let link = "http://127.0.0.1:9/x"
        let page = Self.page.replacingOccurrences(of: "<h1", with: "<a id=\"a\" href=\"\(link)\">out</a><h1")
        viewer.show(.page(html: page), language: .en)
        try await wait(viewer, for: "complete|MEMORY|rgb(0, 128, 0)|no-script")

        _ = await viewer.evaluate("document.getElementById('a').click(); 'clicked'")
        _ = try await poll(every: .milliseconds(50), looks: 400) { !opened.isEmpty }
        #expect(opened == [URL(string: link)!])
        try await wait(viewer, for: "complete|MEMORY|rgb(0, 128, 0)|no-script")
    }
}
