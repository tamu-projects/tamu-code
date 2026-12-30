import Foundation
import Observation

/// What the user is in the middle of doing to the file tree: typing a name (of a new file or folder, or the new
/// name of an entry; one at a time, the tree shows a field for it), or dragging an entry to another folder.
/// What that then does to the disk is the workspace's business.
@MainActor
@Observable
final class TreeEdit {
    enum Kind: Equatable, Sendable { case newFile, newFolder, rename }

    struct Draft: Equatable {
        let kind: Kind
        /// The folder a new entry goes into, or the entry that is renamed
        let target: URL
        /// The folder the tree showed when the typing began
        let root: URL
    }

    /// An entry that is being dragged in the file tree, to be dropped on a folder of the same tree
    struct Carried: Equatable {
        let item: URL
        /// The folder the tree showed when the drag began
        let root: URL
    }

    private(set) var draft: Draft?
    var text = ""
    /// What is dragged. Kept here, not in what the drag carries: only a drag that began in this tree is
    /// taken, and it is moved by the workspace like every other change of the tree.
    @ObservationIgnored private(set) var carried: Carried?
    @ObservationIgnored weak var workspace: Workspace?
    /// The user is being asked about unsaved edits, before something is closed or the app quits. The name is not
    /// used then, whatever happens to the field: using it can ask and save on its own. It is still there when the
    /// user cancels.
    @ObservationIgnored var isHeld = false

    /// How long the dragged entry stays over the arrow of a closed folder before the folder opens. The arrows
    /// of the folders of one level stand in a column: without the wait, a drag along that column would open
    /// every folder it passes.
    nonisolated static let openDelay = Duration.milliseconds(300)
    /// The wait before a folder opens; tests replace it
    @ObservationIgnored var sleep: @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    /// The folder whose arrow the dragged entry is over
    @ObservationIgnored private var held: FileNode?
    @ObservationIgnored private var opening: Task<Void, Never>?

    /// What the tree's view lends while an entry is dragged, so that the list scrolls when the drag is held
    /// at its upper or lower edge
    struct Scroller {
        /// Where the pointer is in the visible part of the list, and how large that part is. nil when the
        /// list is not in a window.
        var pointer: @MainActor () -> (at: CGPoint, in: CGSize)?
        /// Scrolls down by so many points (up when negative)
        var scroll: @MainActor (CGFloat) -> Void
        /// Whether the mouse button is still down. A drag that is given up tells nobody.
        var isDragging: @MainActor () -> Bool
        /// Whose it is: when the project moves to another window, the tree there comes before the old one goes
        let id = UUID()
    }

    @ObservationIgnored var scroller: Scroller?
    /// How often the list is scrolled while the drag is at an edge
    nonisolated static let scrollTick = Duration.milliseconds(16)
    @ObservationIgnored private var scrolling: Task<Void, Never>?

    /// What is selected in the field when it appears: for a rename the name without its extension, as Finder
    /// does, so that typing replaces the name and keeps the extension
    var selection: NSRange? {
        guard let draft, draft.kind == .rename else { return nil }
        let name = draft.target.lastPathComponent as NSString
        let stem = name.deletingPathExtension as NSString
        // A name that is all extension (.gitignore) is selected whole
        return NSRange(location: 0, length: stem.length > 0 ? stem.length : name.length)
    }

    /// Starts typing a name. A draft that was open is given up.
    func begin(_ kind: Kind, at target: URL, drawnFor root: URL) {
        draft = Draft(kind: kind, target: target, root: root)
        text = kind == .rename ? target.lastPathComponent : ""
    }

    /// Uses the name. Nothing typed is a change of mind, not a mistake to report.
    ///
    /// `returningKeyboard` is false when the field lost the keyboard by itself: the user went somewhere else
    /// (the palette, the search field), and typing must stay there. Handing the keyboard to the editor then
    /// would put what is typed next into the document.
    ///
    /// The field that asks says which draft it shows. Its request can arrive late (after a click, or when the
    /// field went away), when another name is being typed already: that one is left alone. Or when the project is
    /// not in front: a name that is still there then was held back when the project was left, and the field only
    /// says that it went away.
    ///
    /// `opening` is false when the project is being closed: a new file is made then, and gets no tab.
    func commit(of shown: Draft? = nil, returningKeyboard: Bool = true, opening: Bool = true) {
        guard let draft, !isHeld else { return }
        if let shown, shown != draft || workspace?.isInFront == false { return }
        let name = text
        drop()
        if let workspace, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            switch draft.kind {
            case .newFile:
                if let file = workspace.createFile(named: name, in: draft.target, drawnFor: draft.root), opening {
                    workspace.open(file)
                }
            case .newFolder:
                workspace.createFolder(named: name, in: draft.target, drawnFor: draft.root)
            case .rename:
                workspace.rename(draft.target, to: name, drawnFor: draft.root)
            }
        }
        if returningKeyboard { workspace?.treeEditEnded() }
    }

    /// The field that shows this draft lost the keyboard, or went away. The name is used a moment later, not inside
    /// the field's own callback: using it can put up an alert and takes the field out of the window. Whether it is
    /// used is decided now: while the user is being asked, showing another project is what took the keyboard, and
    /// by the time the request is made the questions can be over and the project in front again.
    func fieldLostKeyboard(_ shown: Draft?) {
        guard !isHeld, workspace?.isInFront != false else { return }
        Task { commit(of: shown, returningKeyboard: false) }
    }

    func cancel() {
        guard draft != nil else { return }
        drop()
        workspace?.treeEditEnded()
    }

    /// A drag of an entry began
    func pickUp(_ item: URL, drawnFor root: URL) {
        // A drag that was given up may never have said that it left the arrow it was over
        hold(overArrowOf: nil)
        let carried = Carried(item: item, root: root)
        self.carried = carried
        scrollWhileDragging(carried)
    }

    /// For as long as this entry is dragged, the list scrolls when the pointer is at its upper or lower edge.
    /// It ends when the entry is dropped, the folder is switched, another drag begins, or the button is let
    /// go.
    private func scrollWhileDragging(_ carried: Carried) {
        scrolling?.cancel()
        scrolling = Task { [sleep] in
            while !Task.isCancelled, self.carried == carried, let scroller, scroller.isDragging() {
                if let pointer = scroller.pointer() {
                    let speed = TreeScroll.speed(at: pointer.at, in: pointer.in)
                    if speed != 0 { scroller.scroll(speed * TreeScroll.seconds(Self.scrollTick)) }
                }
                await sleep(Self.scrollTick)
            }
        }
    }

    /// The dragged entry was dropped on a folder (or on a file: then its folder is meant). False when there
    /// was nothing to drop or it was not moved.
    @discardableResult
    func putDown(into folder: URL) -> Bool {
        hold(overArrowOf: nil)
        guard let carried else { return false }
        self.carried = nil
        return workspace?.move(carried.item, into: folder, drawnFor: carried.root) != nil
    }

    /// The dragged entry is over the arrow of this folder, or over no arrow any more (nil). A closed folder
    /// opens when the entry stays there, so that it can be dropped on what is in the folder. Nothing is ever
    /// closed: the drag is still over the arrow after the folder has opened.
    func hold(overArrowOf folder: FileNode?) {
        guard folder !== held else { return }
        held = folder
        opening?.cancel()
        opening = nil
        // The dragged folder itself is not opened: nothing can be moved into it
        guard let folder, folder.isDirectory, !folder.isExpanded, let carried,
              carried.item.path != folder.url.path else { return }
        opening = Task { [sleep] in
            await sleep(Self.openDelay)
            // The wait can end after the drag went on, was dropped, or the folder was switched
            guard !Task.isCancelled, held === folder, self.carried == carried else { return }
            folder.setExpanded(true)
        }
    }

    /// Forgets the draft and what is dragged without doing anything (the folder was switched)
    func drop() {
        draft = nil
        text = ""
        carried = nil
        scrolling?.cancel()
        hold(overArrowOf: nil)
    }
}

/// How fast the file tree scrolls while an entry is dragged
enum TreeScroll {
    /// How near an edge the pointer has to be, in points
    static let zone: CGFloat = 28
    /// Points a second, with the pointer on the edge or beyond it
    static let fastest: CGFloat = 900

    /// Points a second, downwards when positive. Nothing while the pointer is not over the list (to its side
    /// or far above or below it), and nothing in its middle; the nearer the edge, the faster.
    static func speed(at point: CGPoint, in size: CGSize) -> CGFloat {
        guard point.x >= 0, point.x <= size.width, point.y >= -zone, point.y <= size.height + zone,
              size.height > zone * 2 else { return 0 }
        if point.y < zone { return -fastest * min((zone - point.y) / zone, 1) }
        if point.y > size.height - zone { return fastest * min((point.y - (size.height - zone)) / zone, 1) }
        return 0
    }

    static func seconds(_ duration: Duration) -> CGFloat {
        CGFloat(duration.components.seconds) + CGFloat(duration.components.attoseconds) / 1e18
    }
}
