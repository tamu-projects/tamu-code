import AppKit
import SwiftUI
import TamuCore

/// Something that shows a file other than as text in the editor. A viewer is created when its tab first shows
/// it and thrown away when the tab stops showing it; nothing of it exists before that, so a session without
/// such tabs pays nothing for the viewers.
@MainActor
protocol Viewer: AnyObject {
    var view: NSView { get }
    /// Lets go of what would outlive the view (helper processes, loads under way)
    func close()
}

extension Viewer {
    func close() {}
}

/// A viewer that shows the preview of a text file. It is handed what the tab's `PreviewModel` made from the
/// text, and again whenever that changes.
@MainActor
protocol PreviewViewer: Viewer {
    func show(_ content: PreviewContent, language: AppLanguage)
}

/// A viewer of a file that is only shown, which can read the file again after it has changed on disk. What
/// cannot be read (it may be half written) leaves what is on screen, except where Quick Look decides that. A
/// 3D model is not one of these: reading a large one takes about a second, and every save would do that.
@MainActor
protocol FileViewer: Viewer {
    func reload(_ file: URL)
}

/// Keeps the viewers and shows the one of the active tab in a container view.
///
/// How long a viewer lives is decided here and nowhere else: from the first time its tab shows it until the
/// workspace says the tab no longer does (the tab was closed, or went back to the editor alone). Switching to
/// another tab keeps it. Discarding on every switch was measured and is worse: the frameworks do not give the
/// memory back, and going back and forth between a PDF and a text file kept adding to it.
@MainActor
final class ViewerController: ViewerBridge {
    let container = ViewerContainerView()
    private var entries: [ObjectIdentifier: Entry] = [:]
    private let blocker: NetworkBlocker
    private let drawer: DiagramDrawer
    private let drawSVG: @MainActor (Data) async -> Data?

    /// `blocker` holds the rules that keep web previews off the network; tests hand one that keeps them in
    /// a temporary folder, a `drawer` with other limits, and a `drawSVG` that is not this program started again
    init(blocker: NetworkBlocker = NetworkBlocker(), drawer: DiagramDrawer? = nil,
         drawSVG: @escaping @MainActor (Data) async -> Data? = SVGDrawer.live) {
        self.blocker = blocker
        self.drawSVG = drawSVG
        self.drawer = drawer ?? DiagramDrawer(blocker: blocker)
    }

    private struct Entry {
        let viewer: any Viewer
        let language: AppLanguage
        /// The revision of the tab's preview that the viewer was last given, or of the file that it last read
        var shownRevision: Int?
    }

    /// The viewer of a tab, if it has been shown and not discarded since
    func viewer(of tab: Tab) -> (any Viewer)? { entries[ObjectIdentifier(tab)]?.viewer }

    var count: Int { entries.count }

    /// Shows the tab's viewer, creating it the first time. A preview is brought up to date with what the
    /// tab's preview model has made, a web preview with what it may do and with the user's copy of Mermaid, and
    /// a file that is only shown with what is on disk; call again when any of these changes. A viewer that is
    /// not on screen does no work.
    func show(_ tab: Tab, language: AppLanguage, policy: WebPreviewPolicy = WebPreviewPolicy(scripts: false, network: false),
              mermaid: URL? = nil) {
        let id = ObjectIdentifier(tab)
        // A message is in the language it was made in, and about the file as it was then
        if let entry = entries[id], entry.viewer is MessageViewer,
           entry.language != language || entry.shownRevision != tab.fileRevision { discardViewer(of: tab) }
        let isNew = entries[id] == nil
        let readsFile = !tab.isText && (isNew || entries[id]?.shownRevision != tab.fileRevision)
        let file = readsFile ? DiskStamp(tab.location.file) : nil
        // A new viewer reads the file when it is made
        var entry = entries[id] ?? Entry(viewer: makeViewer(for: tab, language: language), language: language)
        (entry.viewer as? WebViewer)?.setPolicy(policy)
        (entry.viewer as? WebViewer)?.setMermaid(mermaid)
        if readsFile {
            if !isNew { (entry.viewer as? FileViewer)?.reload(tab.location.file) }
            entry.shownRevision = tab.fileRevision
            tab.fileWasRead(file)
        }
        if let preview = tab.preview, let viewer = entry.viewer as? PreviewViewer,
           entry.shownRevision != preview.revision, let content = preview.content {
            viewer.show(content, language: language)
            entry.shownRevision = preview.revision
        }
        entries[id] = entry
        container.content = entry.viewer.view
    }

    // MARK: - ViewerBridge

    func discardViewer(of tab: Tab) {
        guard let entry = entries.removeValue(forKey: ObjectIdentifier(tab)) else { return }
        if container.content === entry.viewer.view { container.content = nil }
        entry.viewer.close()
    }

    /// A web preview is told what it may do when it is shown. One that is kept and not on screen (its tab
    /// is not the active one, or the diff stands in front of it) would go on under what it was allowed when
    /// it was last shown, a script that the settings no longer allow included. Such previews are thrown
    /// away; shown again, they are made anew. The one on screen is told by the view that shows it.
    func previewPermissionsChanged() {
        for (id, entry) in entries where entry.viewer is WebViewer && entry.viewer.view.window == nil {
            entries[id] = nil
            if container.content === entry.viewer.view { container.content = nil }
            entry.viewer.close()
        }
    }

    /// The user has chosen another copy of Mermaid, or none. The preview on screen, if there is one, is told by the
    /// view that shows it, the others when they are shown.
    func mermaidChanged(to file: URL?) { drawer.file = file }

    /// Whether the tab's viewer has been given what the text of the tab makes now
    private func isUpToDate(_ tab: Tab?) -> Bool {
        guard let tab, let preview = tab.preview else { return false }
        return preview.isUpToDate && entries[ObjectIdentifier(tab)]?.shownRevision == preview.revision
    }

    /// The viewer for a tab. A file that cannot be shown gets a viewer that says so.
    private func makeViewer(for tab: Tab, language: AppLanguage) -> any Viewer {
        let file = tab.location.file
        let viewer: (any Viewer)? = switch tab.viewer {
        case .image: ImageViewer(file: file)
        case .pdf: PDFViewer(file: file)
        case .office: OfficeViewer(file: file)
        // The previews start empty and are filled from the tab's preview model
        case .svg: ImageViewer(draw: drawSVG)
        case .csv: TableViewer()
        case .html: WebViewer(location: tab.location, blocker: blocker)
        case .markdown: markdownViewer(for: tab)
        case .model: ModelViewer(file: file, language: language)
        // A tab without a viewer kind is never shown here
        case nil: nil
        }
        return viewer ?? MessageViewer(L10n.string(.unreadableFile, language))
    }

    private func markdownViewer(for tab: Tab) -> WebViewer {
        let viewer = WebViewer(location: tab.location, blocker: blocker, drawer: drawer)
        viewer.isUpToDate = { [weak self, weak tab] in self?.isUpToDate(tab) ?? false }
        return viewer
    }
}

/// Holds the view of the viewer that is being shown, sized to fill it
final class ViewerContainerView: NSView {
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        // Views do not clip to their bounds by default; a viewer's scroll view must not draw over its neighbors
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    var content: NSView? {
        didSet {
            guard content !== oldValue else { return }
            oldValue?.removeFromSuperview()
            guard let content else { return }
            content.frame = bounds
            content.autoresizingMask = [.width, .height]
            addSubview(content)
        }
    }
}

/// Says why there is nothing to see
@MainActor
final class MessageViewer: Viewer {
    let message: String
    private let box = NSView()
    var view: NSView { box }

    init(_ message: String) {
        self.message = message
        let label = NSTextField(wrappingLabelWithString: message)
        label.alignment = .center
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: box.centerYAnchor),
            label.widthAnchor.constraint(lessThanOrEqualTo: box.widthAnchor, constant: -40),
        ])
    }
}

struct ViewerView: NSViewRepresentable {
    let tab: Tab
    /// The revision of the tab's preview. It is here so that a new one makes SwiftUI call `updateNSView`.
    let revision: Int
    let language: AppLanguage
    let policy: WebPreviewPolicy
    let mermaid: URL?
    let window: WindowContext

    func makeNSView(context: Context) -> ViewerContainerView { window.viewers.container }

    func updateNSView(_ view: ViewerContainerView, context: Context) {
        guard window.shows(tab) else { return }
        window.viewers.show(tab, language: language, policy: policy, mermaid: mermaid)
    }
}
