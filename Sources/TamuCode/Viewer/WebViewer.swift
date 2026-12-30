import AppKit
import TamuCore
import UniformTypeIdentifiers
import WebKit

/// The compiled rules that keep previews off the network. Compiled once, on first use, and shared by the web
/// viewers (owned by the `ViewerController`).
@MainActor
final class NetworkBlocker {
    private let store: WKContentRuleListStore?
    private var task: Task<WKContentRuleList?, Never>?

    /// `store` is where WebKit keeps the compiled rules; nil uses its default place for the app
    init(store: WKContentRuleListStore? = nil) { self.store = store }

    /// nil when the rules could not be compiled. A preview that must stay off the network is not loaded then.
    func rules() async -> WKContentRuleList? {
        if task == nil {
            let store = store ?? .default()
            task = Task {
                try? await store?.compileContentRuleList(
                    forIdentifier: "org.tamucode.preview.network", encodedContentRuleList: WebPreviewPolicy.networkBlockingRules)
            }
        }
        return await task?.value
    }
}

extension WKPreferences {
    /// What reaches the network without loading an address, so that the rules of the `NetworkBlocker` do not see it
    private static let waysAroundTheRules = ["PeerConnectionEnabled", "WebTransportEnabled"]

    /// Turns those off: a script could send what it has read to any host with them, also while the network is closed.
    /// Nothing public does this. False when this WebKit does not have the switches, and the ways may be open.
    func closeWaysAroundTheRules() -> Bool {
        let list = NSSelectorFromString("_features"), set = NSSelectorFromString("_setEnabled:forFeature:"), key = "key"
        guard WKPreferences.responds(to: list), responds(to: set),
              let features = (WKPreferences.self as AnyObject).perform(list)?.takeUnretainedValue() as? [NSObject] else { return false }
        for name in Self.waysAroundTheRules {
            guard let feature = features.first(where: {
                $0.responds(to: NSSelectorFromString(key)) && $0.value(forKey: key) as? String == name
            }) else { return false }
            typealias Setter = @convention(c) (WKPreferences, Selector, ObjCBool, NSObject) -> Void
            unsafeBitCast(method(for: set), to: Setter.self)(self, set, false, feature)
        }
        return true
    }
}

/// Shows the preview of an HTML or Markdown file in a web view.
///
/// The page is not loaded from a `file:` URL. It has an address in the preview's own scheme, and every request
/// in that scheme is answered here: the document with the text from the editor, a related file only if
/// `PreviewAddress` allows it. What the page may do beyond that (scripts, the network, where it may navigate)
/// is decided by its `WebPreviewPolicy`; by default it is static.
///
/// Known limit, measured: with scripts allowed and the network closed, no request leaves the app, but a script
/// that clicks a link makes WebKit open a connection to the link's host before the navigation is refused
/// (no data is sent on it). See `docs/hardening-scope.md`.
@MainActor
final class WebViewer: NSObject, PreviewViewer, WKNavigationDelegate, WKUIDelegate {
    private let webView: PageView
    private let resources: PreviewResources
    private let documentURL: URL
    /// Draws the Mermaid diagrams of a Markdown file; nil for a page that is shown as it is
    private let drawer: DiagramDrawer?
    /// Whether the page is made from the text as it is now. Set by whoever knows the text.
    var isUpToDate: () -> Bool = { true }
    /// The user's copy of Mermaid. Without one a diagram stays the code it is written as.
    private var mermaid: URL?
    /// The page as it was made, and those of its diagrams that have been drawn
    private var page: DiagramPage?
    private var diagrams: [DiagramSource: Diagram] = [:]
    /// Which file the diagrams were drawn with: another one can take its place
    private var mermaidVersion: DiskStamp?
    private var drawing: Task<Void, Never>?
    /// The diagram that is being drawn
    private var current: DiagramSource?
    /// The text was edited, or the user came back, since the diagrams were last gone through from the first on
    private var asksAgain = false
    /// Shows what there is, again and again, if drawing takes longer than `patience`
    private var soon: Task<Void, Never>?
    private static let patience = Duration.milliseconds(300)
    /// What is on screen is not yet the page with the diagrams there are
    private var needsShowing = false
    /// Pictures that the page has had are missing from it and on their way: it is shorter only for a moment
    private var isShort = false
    /// The pictures that were in it when it was last not short
    private var pictures: [DiagramSource: Int] = [:]
    private(set) var policy = WebPreviewPolicy(scripts: false, network: false)
    /// The rules, once compiled. `blockerReady` tells "not yet" from "failed".
    private var rules: WKContentRuleList?
    private var blockerReady = false
    private var rulesAttached = false
    private var hasLoaded = false
    /// Whether the rules are all there is to see to while the network is closed (`closeWaysAroundTheRules`)
    private let isClosedOtherwise: Bool
    /// The page was loaded again after its process went away. A page that takes its process down with it would do so
    /// again and again: once is enough until there is another one.
    private var hasRevived = false
    /// Counts the reloads asked for, so that only the last one of a burst is carried out
    private var generation = 0
    /// Where the page is to stay when it is loaded again. nil before it has been loaded.
    private var place: Place?
    /// Where that brought it, and with which `generation`: a page that is shorter for a moment, until its pictures
    /// are there, does not go as far. Anywhere else, the user has scrolled since. nil while it is being loaded.
    private var landed: (place: Place, generation: Int)?
    /// The load that was asked for last, until its page is there. An earlier one can still report its end: that
    /// says nothing about the page to come.
    private var loading: WKNavigation?
    var openInBrowser: (URL) -> Void = { NSWorkspace.shared.open($0) }

    var view: NSView { webView }

    init(location: DocumentLocation, blocker: NetworkBlocker, drawer: DiagramDrawer? = nil) {
        self.drawer = drawer
        documentURL = PreviewAddress.documentURL(for: location)
        resources = PreviewResources(location: location)
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(resources, forURLScheme: PreviewAddress.scheme)
        // Nothing of a preview is kept on disk: no cookies, no cache
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        isClosedOtherwise = configuration.preferences.closeWaysAroundTheRules()
        webView = PageView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.onWindowChange = { [weak self] in self?.windowChanged(isOnScreen: $0) }
        Task { [weak self] in
            let rules = await blocker.rules()
            guard let self else { return }
            self.rules = rules
            self.blockerReady = true
            self.reload()
        }
    }

    func close() {
        stopDrawing()
        page = nil
        generation += 1
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.onWindowChange = nil
        resources.html = nil
        // The page goes, and with it whatever it was running: a script that was allowed must not go on in
        // a preview that was thrown away, for as long as something still holds the view
        webView.loadHTMLString("", baseURL: nil)
    }

    // MARK: - PreviewViewer

    func show(_ content: PreviewContent, language: AppLanguage) {
        guard case .page(let html) = content else { return }
        hasRevived = false
        if drawer == nil {
            resources.html = html
            reload()
        } else {
            page = DiagramPage(html: html)
            needsShowing = true
            drawDiagrams()
        }
    }

    /// Takes the user's copy of Mermaid. The diagrams are drawn again when it is another one.
    func setMermaid(_ new: URL?) {
        // Told even if nothing is new here: the preview that was shown before may have had another one
        drawer?.file = new
        guard drawer != nil, new != mermaid else { return }
        stopDrawing()
        mermaid = new
        diagrams = [:]
        needsShowing = true
        drawDiagrams()
    }

    /// Off screen nothing is drawn: what is on screen would have to wait for it. Back again, it goes on, and the
    /// file with Mermaid may be another one by now, or be there at last. So it may when the user comes back to the
    /// window, from Finder or from the settings.
    private func windowChanged(isOnScreen: Bool) {
        if isOnScreen { drawDiagrams() } else { stopDrawing() }
    }

    /// For tests: diagrams are being drawn
    var isDrawing: Bool { drawing != nil }
    /// For tests: the page that was asked for last is there, and has been brought to its place
    var isInPlace: Bool { landed?.generation == generation }

    /// Shows the page, and draws those of its diagrams that have not been drawn. A picture that is there is used
    /// again, so an edit elsewhere in the text costs nothing. The text does not wait for the others for longer
    /// than it takes to draw a common diagram; until they are there, they are code.
    private func drawDiagrams() {
        guard let page else { return }
        let sources = Set(page.sources)
        diagrams = diagrams.filter { sources.contains($0.key) }
        guard let drawer, let mermaid, !sources.isEmpty else {
            stopDrawing()
            return showIfNeeded()
        }
        if resources.html == nil || sources.allSatisfy({ diagrams[$0] != nil }) { showIfNeeded() }
        // What is being drawn is still wanted: it goes on, with this page after it. Begun again with every edit,
        // one that takes long would never come to an end, and those after it would never have their turn.
        if drawing != nil, current.map(sources.contains) ?? true {
            asksAgain = true
            return
        }
        stopDrawing()
        soon = Task { [weak self] in
            while true {
                try? await Task.sleep(for: Self.patience)
                guard !Task.isCancelled, let self else { return }
                self.showIfNeeded()
            }
        }
        drawing = Task { [weak self] in
            repeat {
                await self?.drawMissing(with: mermaid, by: drawer)
            } while !Task.isCancelled && self?.asksAgain == true
            guard !Task.isCancelled, let self else { return }
            self.stopDrawing()
            self.showIfNeeded()
            // Whatever is missing now does not come, unless the text has changed, or the user has chosen another
            // Mermaid: then this viewer is told soon
            if self.isUpToDate(), drawer.file == mermaid {
                self.isShort = false
                self.pictures = self.drawn
                self.settle()
            }
        }
    }

    /// Goes through the diagrams from the first on. The page and the file can be others after each one.
    private func drawMissing(with mermaid: URL, by drawer: DiagramDrawer) async {
        asksAgain = false
        diagrams = diagrams.filter { $0.value != .interrupted }
        while true {
            let answer = await drawer.version(of: mermaid)
            // The disk does not say: the pictures that are there stay
            guard !Task.isCancelled, let version = answer else { return }
            if version != mermaidVersion {
                mermaidVersion = version
                if !diagrams.isEmpty { needsShowing = true }
                diagrams = [:]
            }
            guard let version, let source = page?.sources.first(where: { diagrams[$0] == nil }) else { return }
            current = source
            // nil: there is no Mermaid to be had, not for the others either, or another page is on its way
            let made = await drawer.draw(source, with: mermaid, version: version) { isUpToDate() }
            guard !Task.isCancelled, let made else { return }
            diagrams[source] = made
            needsShowing = true
        }
    }

    private func stopDrawing() {
        soon?.cancel()
        soon = nil
        drawing?.cancel()
        drawing = nil
        current = nil
    }

    private func showIfNeeded() {
        guard needsShowing, let page else { return }
        needsShowing = false
        resources.html = page.html(with: diagrams)
        reload()
        // Each by itself: a new one does not make up for one that is missing
        let drawn = drawn
        isShort = mermaid != nil && page.sources.contains { diagrams[$0] == nil }
            && pictures.contains { drawn[$0.key, default: 0] < $0.value }
        if !isShort { pictures = drawn }
    }

    /// The pictures there are for the page, and how often each is in it
    private var drawn: [DiagramSource: Int] {
        var counts: [DiagramSource: Int] = [:]
        for source in page?.sources ?? [] {
            if case .drawn = diagrams[source] { counts[source, default: 0] += 1 }
        }
        return counts
    }

    /// Applies what the preview may do. The page is loaded again when that changed.
    func setPolicy(_ new: WebPreviewPolicy) {
        guard new != policy else { return }
        policy = new
        hasRevived = false
        reload()
    }

    // MARK: - Loading

    /// Loads the page again with the current text and policy, keeping the place it was scrolled to
    private func reload() {
        guard blockerReady, resources.html != nil else { return }
        if policy.network {
            if rulesAttached { webView.configuration.userContentController.removeAllContentRuleLists() }
            rulesAttached = false
        } else {
            // Without the rules the page would reach the network: it is not loaded at all
            guard let rules else {
                // …and a page that was loaded while the network was allowed does not stay. An empty page
                // takes its place, under the document's own address (the only one the page may go to).
                if hasLoaded {
                    hasLoaded = false
                    landed = nil
                    generation += 1
                    webView.loadHTMLString("", baseURL: documentURL)
                }
                return
            }
            if !rulesAttached { webView.configuration.userContentController.add(rules) }
            rulesAttached = true
        }
        generation += 1
        let expected = generation
        // A page that is still being loaded has not been brought to its place: where it is says nothing
        guard hasLoaded, let landed else {
            hasLoaded = true
            loading = webView.load(URLRequest(url: documentURL))
            return
        }
        // Evaluated by the app, so it works in a page whose own scripts are off
        webView.evaluateJavaScript(Place.script) { [weak self] value, _ in
            guard let self, self.generation == expected else { return }
            if let now = Place(value), !now.isClose(to: landed.place) { self.place = now }
            self.landed = nil
            self.loading = self.webView.load(URLRequest(url: self.documentURL))
        }
    }

    /// Where a page is that is as long as it gets is its place, once it is loaded: held to one that it is too short
    /// for, it would run after its own end with everything that is added to it.
    private func settle() {
        if !isShort, let landed, landed.generation == generation { place = landed.place }
    }

    // MARK: - WKNavigationDelegate, WKUIDelegate

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, preferences: WKWebpagePreferences,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        preferences.allowsContentJavaScript = policy.scripts && (policy.network || isClosedOtherwise)
        guard let url = action.request.url else {
            decisionHandler(.cancel, preferences)
            return
        }
        // No target frame: the page asked for a new window, which is treated as a navigation of the page
        let decision = policy.navigation(to: url, document: documentURL, isMainFrame: action.targetFrame?.isMainFrame ?? true,
                                         isLinkClick: action.navigationType == .linkActivated)
        if decision == .openInBrowser { openInBrowser(url) }
        decisionHandler(decision == .allow ? .allow : .cancel, preferences)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if navigation === loading { loading = nil }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // It has loaded itself again: WebKit keeps its place
        guard landed == nil, loading == nil else { return }
        let expected = generation
        // The first time there is nowhere to bring it: it is where it went by itself, or the user has scrolled it
        let back = place.map { "window.scrollTo(\($0.x), \($0.y)); " } ?? ""
        webView.evaluateJavaScript(back + Place.script) { [weak self] value, _ in
            guard let self, self.generation == expected else { return }
            self.landed = Place(value).map { ($0, expected) }
            self.settle()
        }
    }

    /// The process behind the page is gone, and the page with it, be it that it was there or that it was being loaded.
    /// It comes back to where it was when it was loaded last: nobody can be asked where the user has scrolled it since.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard !hasRevived else { return }
        hasRevived = true
        landed = nil
        reload()
    }

    /// The preview opens no windows
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        nil
    }

    /// For tests: runs a script in the page (it runs even when the page's own scripts are off) and returns
    /// its result if that is a string
    func evaluate(_ script: String) async -> String? {
        await withCheckedContinuation { continuation in
            webView.evaluateJavaScript(script) { value, _ in continuation.resume(returning: value as? String) }
        }
    }
}

/// A place that a page is scrolled to
private struct Place {
    let x, y: Double

    /// Asks for it; the initializer below takes the answer
    static let script = "[window.scrollX, window.scrollY]"

    init?(_ answer: Any?) {
        guard let position = answer as? [Double], position.count == 2 else { return nil }
        (x, y) = (position[0], position[1])
    }

    func isClose(to other: Place) -> Bool { abs(x - other.x) < 1 && abs(y - other.y) < 1 }
}

/// Says when it comes on screen and when it leaves, whichever of the views around it was the reason, and when the
/// user comes back to its window
private final class PageView: WKWebView {
    var onWindowChange: ((_ isOnScreen: Bool) -> Void)?
    private var observer: (any NSObjectProtocol)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = window.map {
            NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: $0, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onWindowChange?(true) }
            }
        }
        onWindowChange?(window != nil)
    }
}

/// Answers the requests of one preview in the preview's scheme
@MainActor
private final class PreviewResources: NSObject, WKURLSchemeHandler {
    /// Related files larger than this are not served (they would be read into memory whole)
    nonisolated static let maxFileSize = 64 * 1024 * 1024

    private let location: DocumentLocation
    /// The document, as text from the editor
    var html: String?
    /// The requests that are waiting for their file. A request that WebKit stopped must not be answered any
    /// more (answering it raises an exception), so each answer checks that its request is still here.
    private var waiting = Set<ObjectIdentifier>()

    init(location: DocumentLocation) { self.location = location }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        switch PreviewAddress.target(of: url, for: location) {
        case .document:
            guard let html else {
                task.didFailWithError(URLError(.resourceUnavailable))
                return
            }
            Self.answer(task, url: url, data: Data(html.utf8), type: "text/html; charset=utf-8")
        case .file(let file):
            let id = ObjectIdentifier(task)
            waiting.insert(id)
            Task {
                let data = await Task.detached(priority: .userInitiated) { Self.read(file) }.value
                guard waiting.remove(id) != nil else { return } // stopped meanwhile
                if let data {
                    let type = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                    Self.answer(task, url: url, data: data, type: type)
                } else {
                    task.didFailWithError(URLError(.fileDoesNotExist))
                }
            }
        case .refused:
            task.didFailWithError(URLError(.noPermissionsToReadFile))
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        waiting.remove(ObjectIdentifier(task))
    }

    private static func answer(_ task: any WKURLSchemeTask, url: URL, data: Data, type: String) {
        // Not cached: a stylesheet edited next to the document shows on the next reload
        let headers = ["Content-Type": type, "Content-Length": String(data.count), "Cache-Control": "no-store"]
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)
            ?? URLResponse(url: url, mimeType: nil, expectedContentLength: data.count, textEncodingName: nil)
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    /// The file's content, read whole and not mapped (another process may truncate it meanwhile)
    private nonisolated static func read(_ file: URL) -> Data? {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int,
              size <= maxFileSize else { return nil }
        return try? Data(contentsOf: file)
    }
}
