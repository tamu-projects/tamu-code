import Foundation
import Observation
import TamuCore

/// The preview of one text file: follows the document while the tab shows the preview, and does nothing while
/// it does not.
///
/// The preview is made again when typing has paused, not on every keystroke. A result that was made from a
/// text that has changed since is dropped (`Document.editVersion`), as with highlighting.
@MainActor
@Observable
final class PreviewModel {
    /// How long typing has to pause before the preview follows
    nonisolated static let delay = Duration.milliseconds(300)

    let kind: ViewerKind
    /// What to show. nil before the first result, and while the tab does not show the preview.
    private(set) var content: PreviewContent?
    /// Advances whenever `content` changes, so that a view can tell cheaply whether it is up to date
    private(set) var revision = 0
    /// The version of the text that `content` was made from
    @ObservationIgnored private var version: Int?
    /// `content` is what the text gives as it is now. It is not from an edit until typing has paused and the next
    /// preview is made, however long that takes.
    var isUpToDate: Bool { version != nil && version == document?.editVersion }

    @ObservationIgnored private weak var document: Document?
    @ObservationIgnored private let environment: DocumentEnvironment
    @ObservationIgnored private var isShown = false
    @ObservationIgnored private var task: Task<Void, Never>?

    init(document: Document, kind: ViewerKind, environment: DocumentEnvironment) {
        self.document = document
        self.kind = kind
        self.environment = environment
        document.onTextChanged = { [weak self] in self?.textChanged() }
    }

    /// The tab started or stopped showing the preview
    func setShown(_ shown: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        if shown {
            schedule(delay: .zero)
        } else {
            task?.cancel()
            task = nil
            set(nil)
        }
    }

    private func textChanged() {
        if isShown { schedule(delay: Self.delay) }
    }

    private func schedule(delay: Duration) {
        task?.cancel()
        let environment = environment
        let kind = kind
        task = Task { [weak self] in
            if delay > .zero { await environment.sleep(delay) }
            guard !Task.isCancelled, let document = self?.document else { return }
            let version = document.editVersion
            let made = await environment.preview(document.storage.string, kind)
            // Every edit replaces this task; a text loaded from disk meanwhile is caught by the version
            guard let self, !Task.isCancelled, self.isShown, document.editVersion == version else { return }
            self.set(made)
            self.version = version
        }
    }

    private func set(_ new: PreviewContent?) {
        // What was made is not compared with what is shown: to `==` an "é" and an "e" with a combining
        // accent are one text, and the preview would not follow such an edit. Only nothing after nothing
        // is no change.
        guard new != nil || content != nil else { return }
        version = nil
        content = new
        revision += 1
    }
}
