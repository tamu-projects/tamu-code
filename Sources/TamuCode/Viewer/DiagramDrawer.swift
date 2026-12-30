import Foundation
import TamuCore
import WebKit

/// Draws Mermaid diagrams with the user's own copy of Mermaid (the app brings none; the settings say where it
/// is). Owned by the `ViewerController`.
///
/// Mermaid is a script, and a Markdown preview runs none. So it runs here, in a web view of its own that is
/// never on screen, and all that leaves it is the text of an SVG image. That web view is kept off the network,
/// has no way to read files, and goes nowhere. It is made for the first diagram and let go when none has been
/// asked for in a while.
@MainActor
final class DiagramDrawer: NSObject, WKNavigationDelegate {
    /// Files larger than this are not read (Mermaid has 3 to 4 MB)
    nonisolated static let maxFileSize = 32 * 1024 * 1024
    /// How long one diagram may take: it can keep Mermaid busy for good
    private let limit: Duration
    /// How long each step on the way there may take: the disk may not answer. Only tests change this and the next.
    var stepLimit = Duration.seconds(5)
    /// How long the web view stays after the last diagram: typing goes on without starting it again
    var idleTime = Duration.seconds(30)

    /// The user's copy of Mermaid. One that is no longer it is given nothing more, and is not loaded to the end: the
    /// next would wait for it.
    var file: URL? {
        didSet { if let preparing, preparing.file != file { preparing.task.cancel() } }
    }

    private let blocker: NetworkBlocker
    private(set) var page: (webView: WKWebView, file: URL, version: DiskStamp)?
    private var onLoad: (() -> Void)?
    /// The web view while it is being made, and the file it is made with
    private var preparing: (file: URL, task: Task<WKWebView?, Never>)?
    /// One diagram is drawn at a time: the settings of Mermaid are those of its whole page
    private var isBusy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var idle: Task<Void, Never>?
    private let look: @Sendable (URL) -> DiskStamp??
    /// What the disk was asked and has not answered, and who still waits for that
    private var asked: [Question: [Answer]] = [:]
    /// For tests
    var waitingForTheDisk: Int { asked.values.reduce(0) { $0 + $1.count } }

    private enum Question: Hashable {
        case version(URL)
        case script(URL, DiskStamp)
    }

    /// What a step came to
    private enum Outcome {
        case text(String)
        /// Which file is there; nil when there is none
        case file(DiskStamp?)
        case failure
    }

    /// `look` says which file is there; tests hand in one that does not answer
    init(blocker: NetworkBlocker, limit: Duration = .seconds(5),
         look: @escaping @Sendable (URL) -> DiskStamp?? = { DiagramDrawer.look($0) }) {
        self.blocker = blocker
        self.limit = limit
        self.look = look
    }

    var isResting: Bool { page == nil }

    /// Which file is there now, or that there is none: pictures that were made with another one are out of date.
    /// nil when the disk does not say, which tells nothing about the pictures.
    func version(of file: URL) async -> DiskStamp?? {
        if case .file(let version) = await ask(.version(file)) { version } else { nil }
    }

    /// An error of the disk may pass, and is no answer. Only that there is no such file is one.
    nonisolated static func look(_ file: URL) -> DiskStamp?? {
        if let stamp = DiskStamp(file) { return stamp }
        return access(file.path, F_OK) != 0 && (errno == ENOENT || errno == ENOTDIR) ? .some(nil) : nil
    }

    /// Draws one diagram with the Mermaid in `file`, after those that were asked for before.
    ///
    /// nil when it was not tried: there is no Mermaid to be had from the file, the user has chosen another one, the
    /// task was cancelled, or `isWanted` said no. That is looked at last of all, after what can take seconds: a
    /// script keeps what has reached it. A cancelled one that is there already is stopped: whatever comes next does
    /// not wait for it.
    func draw(_ source: DiagramSource, with file: URL, version: DiskStamp, isWanted: () -> Bool = { true }) async -> Diagram? {
        await takeTurn()
        defer { passTurn() }
        guard !Task.isCancelled, file == self.file else { return nil }
        idle?.cancel()
        defer { rest() }
        // Not cancelled with the diagram: the next one needs the web view as well
        let task = Task { await prepared(with: file, version: version) }
        preparing = (file, task)
        let ready = await task.value
        preparing = nil
        guard let webView = ready, !Task.isCancelled, file == self.file, isWanted() else { return nil }
        let outcome = await withLimit(limit) { answer in
            webView.callAsyncJavaScript(Self.drawing, arguments: ["source": source.text], in: nil, in: .page) {
                answer.give(Self.text(try? $0.get()))
            }
        }
        if case .text(let json) = outcome,
           let texts = try? JSONDecoder().decode([String].self, from: Data(json.utf8)), !texts.isEmpty {
            return texts.count == 2 ? .drawn(light: texts[0], dark: texts[1]) : .failed(texts[0])
        }
        // It may still be at it
        letGo()
        if Task.isCancelled { return nil }
        if case .failure = outcome { return .interrupted }
        return .gaveUp
    }

    private func takeTurn() async {
        if isBusy {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            isBusy = true
        }
    }

    private func passTurn() {
        if waiting.isEmpty { isBusy = false } else { waiting.removeFirst().resume() }
    }

    // MARK: - The web view

    /// The web view with Mermaid in it. nil when that cannot be had.
    private func prepared(with file: URL, version: DiskStamp) async -> WKWebView? {
        if let page, page.file == file, page.version == version { return page.webView }
        letGo()
        // Without the rules it could reach the network: nothing is drawn then
        guard let rules = await blocker.rules() else { return nil }
        guard case .text(let script) = await ask(.script(file, version)) else { return nil }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(rules)
        guard configuration.preferences.closeWaysAroundTheRules() else { return nil }
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 900), configuration: configuration)
        webView.navigationDelegate = self
        page = (webView, file, version)
        let loaded = await withLimit(stepLimit) { answer in
            onLoad = { answer.give(.text("")) }
            webView.loadHTMLString(Self.emptyPage, baseURL: nil)
        }
        onLoad = nil
        // Evaluated, not put into the page: a script that declares `mermaid` does so for the whole page
        if case .text = loaded, case .text("function") = await withLimit(stepLimit, { answer in
            webView.evaluateJavaScript(script + "\n;typeof mermaid.render") { value, _ in answer.give(Self.text(value)) }
        }) { return webView }
        letGo()
        return nil
    }

    private static func text(_ value: Any?) -> Outcome { (value as? String).map(Outcome.text) ?? .failure }

    /// Lets the web view go once nothing has been asked for in a while
    private func rest() {
        guard page != nil else { return }
        idle = Task { [weak self, idleTime] in
            try? await Task.sleep(for: idleTime)
            if !Task.isCancelled { self?.letGo() }
        }
    }

    private func letGo() {
        idle?.cancel()
        page?.webView.navigationDelegate = nil
        page = nil
    }

    /// What `start` gives as the answer, or nil when the time is up or the task was cancelled. Whatever comes after
    /// the first is dropped.
    private func withLimit(_ limit: Duration, _ start: (Answer) -> Void) async -> Outcome? {
        let answer = Answer()
        let timer = Task {
            try? await Task.sleep(for: limit)
            if !Task.isCancelled { answer.give(nil) }
        }
        defer { timer.cancel() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation {
                answer.continuation = $0
                start(answer)
            }
        } onCancel: {
            Task { @MainActor in answer.give(nil) }
        }
    }

    @MainActor
    private final class Answer {
        var continuation: CheckedContinuation<Outcome?, Never>?
        var isGiven: Bool { continuation == nil }

        func give(_ outcome: Outcome?) {
            continuation?.resume(returning: outcome)
            continuation = nil
        }
    }

    /// Asks the disk, for no longer than a step may take. One that does not answer keeps the thread that it was
    /// asked on: so the same is not asked again until it is answered, and not on one of the few threads that
    /// Swift's tasks share.
    private func ask(_ question: Question) async -> Outcome? {
        // Nothing is kept for one who has stopped waiting
        defer { asked[question]?.removeAll { $0.isGiven } }
        return await withLimit(stepLimit) { answer in
            if asked[question] != nil {
                asked[question]?.append(answer)
                return
            }
            asked[question] = [answer]
            DispatchQueue.global(qos: .userInitiated).async { [look] in
                let outcome: Outcome? = switch question {
                case .version(let file): look(file).map(Outcome.file)
                case .script(let file, _): Self.read(file).map(Outcome.text)
                }
                Task { @MainActor in
                    self.asked.removeValue(forKey: question)?.forEach { $0.give(outcome ?? .failure) }
                }
            }
        }
    }

    private nonisolated static func read(_ file: URL) -> String? {
        guard let values = try? FilePath.canonical(file).resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize, size <= maxFileSize else { return nil }
        return try? String(contentsOf: file, encoding: .utf8)
    }

    /// The page loads nothing and runs nothing that is written in it: a diagram's text is put into it while
    /// Mermaid works. What the app evaluates runs all the same.
    private static let emptyPage = """
        <!doctype html><html><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" \
        content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:"></head><body></body></html>
        """

    /// The two images, or the one message that says what is wrong with the source.
    /// An image needs a size of its own, which Mermaid leaves out of most diagrams, and has to be XML. A text that
    /// Mermaid has cut in the middle of an emoji is none to Swift until that is mended.
    private static let drawing = """
        const image = svg => {
          const root = new DOMParser().parseFromString(svg, "text/html").querySelector("svg");
          const box = (root.getAttribute("viewBox") || "").trim().split(/[\\s,]+/).map(Number);
          if (box.length === 4 && box[2] > 0 && box[3] > 0) {
            root.setAttribute("width", box[2]);
            root.setAttribute("height", box[3]);
            root.style.maxWidth = "";
          }
          return new XMLSerializer().serializeToString(root).toWellFormed();
        };
        const images = [];
        try {
          for (const theme of ["default", "dark"]) {
            mermaid.initialize({startOnLoad: false, securityLevel: "strict", theme, htmlLabels: false,
              flowchart: {htmlLabels: false}, fontFamily: "-apple-system, sans-serif", suppressErrorRendering: true});
            images.push(image((await mermaid.render("diagram", source)).svg));
          }
          return JSON.stringify(images);
        } catch (error) {
          return JSON.stringify([String(error && error.message || error).toWellFormed()]);
        } finally {
          document.body.replaceChildren();
        }
        """

    // MARK: - WKNavigationDelegate

    /// The empty page is all there is to load
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        decisionHandler(onLoad != nil && action.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { onLoad?() }

    /// The process behind it is gone, perhaps long after the last diagram: the next one gets a new one
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === page?.webView { letGo() }
    }
}
