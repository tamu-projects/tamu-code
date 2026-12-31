import AppKit
import SwiftUI
import TamuCore

/// The files of the open folder as a tree. AppKit draws it: rows of SwiftUI views took about 3 MB more
/// (`docs/measurements.md`).
///
/// A plain table and not an outline: which folders are open is the business of `FileNode`, and an outline
/// would keep an answer of its own to the same question.
struct FileTree: NSViewRepresentable {
    let workspace: Workspace
    @Environment(\.theme) private var theme
    @Environment(\.icons) private var icons
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var scale

    private var look: TreeLook { TreeLook(theme: theme, icons: icons, light: colorScheme == .light, scale: scale) }

    func makeCoordinator() -> FileTreeController { FileTreeController(workspace: workspace, look: look) }

    func makeNSView(context: Context) -> FileTreeView {
        context.coordinator.attach()
        return context.coordinator.view
    }

    func updateNSView(_ view: FileTreeView, context: Context) { context.coordinator.look = look }

    static func dismantleNSView(_ view: FileTreeView, coordinator: FileTreeController) { coordinator.detach() }
}

// MARK: - Rows

/// One row of the file tree
struct TreeRow: Equatable {
    enum Content: Equatable {
        case entry
        /// The entry with a field in place of its name
        case renamed
        /// The field for the name of a new file or folder, first among the entries of the folder `node`
        case newEntry
    }

    let node: FileNode
    let content: Content
    /// The opened folder itself heads the tree at depth 0. It is always open: it has no arrow and does not
    /// take clicks.
    let depth: Int
    var isOpen = false
    /// git ignores the entry, or a folder it is in: git names an ignored folder alone, not what is in it
    var isIgnored = false
    /// How the file differs from the last commit, or what is in the folder. The opened folder itself says nothing:
    /// the number on the git panel's icon does.
    var change: ChangedFile.Status?

    static func == (a: Self, b: Self) -> Bool {
        a.isSameRow(as: b) && a.isOpen == b.isOpen && a.isIgnored == b.isIgnored && a.change == b.change
    }

    /// Whether the two are one row of the table, which may look different by now
    func isSameRow(as other: Self) -> Bool { node === other.node && content == other.content && depth == other.depth }

    /// Every row there is, in sight or not
    @MainActor
    static func all(of workspace: Workspace) -> [TreeRow] {
        guard let root = workspace.fileTree else { return [] }
        let ignored = workspace.git.ignored, marks = workspace.git.changeMarks
        let naming = workspace.treeEdit.draft.map { (path: $0.target.path, isRename: $0.kind == .rename) }
        var rows: [TreeRow] = []
        func add(_ node: FileNode, _ depth: Int, insideIgnored: Bool) {
            let path = node.url.path
            let isIgnored = insideIgnored || ignored.contains(path)
            let isOpen = node.isDirectory && node.isExpanded
            let named = naming?.path == path ? naming : nil
            rows.append(TreeRow(node: node, content: named?.isRename == true ? .renamed : .entry, depth: depth,
                                isOpen: isOpen, isIgnored: isIgnored, change: depth == 0 ? nil : marks[path]))
            if node.isDirectory, named?.isRename == false { rows.append(TreeRow(node: node, content: .newEntry, depth: depth + 1)) }
            guard isOpen, let children = node.children else { return }
            for child in children { add(child, depth + 1, insideIgnored: isIgnored) }
        }
        add(root, 0, insideIgnored: false)
        return rows
    }

    /// The rows to take out of the table (by their place in `old`) and to put in (by their place in `new`).
    /// What is the same at both ends stays; so does the row a name is typed into, wherever it is. Its field
    /// would lose the keyboard with its row, and that uses the name before the user is done.
    static func change(from old: [TreeRow], to new: [TreeRow]) -> (removed: IndexSet, inserted: IndexSet) {
        var removed = IndexSet(), inserted = IndexSet()
        func compare(_ a: ArraySlice<TreeRow>, _ b: ArraySlice<TreeRow>) {
            let head = zip(a, b).prefix { $0.isSameRow(as: $1) }.count
            let a = a.dropFirst(head), b = b.dropFirst(head)
            let tail = zip(a.reversed(), b.reversed()).prefix { $0.isSameRow(as: $1) }.count
            removed.insert(integersIn: a.startIndex..<(a.endIndex - tail))
            inserted.insert(integersIn: b.startIndex..<(b.endIndex - tail))
        }
        if let was = old.firstIndex(where: { $0.content != .entry }), let now = new.firstIndex(where: { $0.content != .entry }),
           old[was].isSameRow(as: new[now]) {
            compare(old[..<was], new[..<now])
            compare(old[(was + 1)...], new[(now + 1)...])
        } else {
            compare(old[...], new[...])
        }
        return (removed, inserted)
    }

    // MARK: Where things are in a row, from its left edge

    static let arrowWidth: CGFloat = 10
    /// Between the arrow, the icon and the name
    static let gap: CGFloat = 4
    /// How far outside the arrow, to its left and to its right, a dragged entry still counts as over it. The
    /// arrow alone is too small to hold a drag on; on the left this reaches the edge of the list from the first
    /// arrow, on the right it is the gap before the icon.
    static let arrowSlack: (left: CGFloat, right: CGFloat) = (Theme.Metrics.contentInset, gap)

    /// Where the arrow begins. The children of the opened folder start under its icon.
    static func leading(depth: Int) -> CGFloat {
        CGFloat(max(depth - 1, 0)) * Theme.Metrics.indent + Theme.Metrics.contentInset
    }

    /// Where the icon begins. The arrow's place is kept for files too, so that names line up with their folder's.
    static func iconLeading(depth: Int) -> CGFloat { leading(depth: depth) + (depth == 0 ? 0 : arrowWidth + gap) }

    /// Whether a dragged entry at `x` is over the arrow of a row at `depth`
    static func isOverArrow(x: CGFloat, depth: Int) -> Bool {
        let start = leading(depth: depth)
        return x >= start - arrowSlack.left && x <= start + arrowWidth + arrowSlack.right
    }
}

/// What the rows are drawn with
struct TreeLook: Equatable {
    let theme: Theme
    let icons: IconLibrary?
    let light: Bool
    /// How many pixels a point has on the window's screen
    let scale: CGFloat

    static func == (a: Self, b: Self) -> Bool {
        a.theme == b.theme && a.icons === b.icons && a.light == b.light && a.scale == b.scale
    }

    /// The image of the user's for the row, or that there is none
    @MainActor
    func chosenIcon(_ row: TreeRow) -> IconLibrary.Shown {
        let name = row.node.url.lastPathComponent
        guard let icons else { return .own }
        return row.node.isDirectory ? icons.folder(name, open: row.isOpen, root: row.depth == 0, light: light) : icons.file(name, light: light)
    }

    @MainActor
    func icon(_ row: TreeRow) -> CGImage? {
        switch chosenIcon(row) {
        case .image(let image): return image
        case .pending: return nil
        case .own:
            let name = row.node.url.lastPathComponent
            return BuiltInIconImages.image(row.node.isDirectory ? .folder(name, isOpen: row.isOpen, isRoot: row.depth == 0)
                                               : .file(name, path: row.node.url.path),
                                           from: icons, theme: theme, light: light, scale: scale)
        }
    }
}

// MARK: - The table

/// Shows the rows of the workspace's file tree in a table and passes on what the user does with them
@MainActor
final class FileTreeController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSDraggingSource {
    private let workspace: Workspace
    let view = FileTreeView()
    let table = FileTable()
    /// What the table shows. The model can be ahead of it for a moment: a click is about a row of these.
    private(set) var rows: [TreeRow] = []
    /// The file in front of the user, whose row is marked
    private var shownPath: String?
    /// The folder a dragged entry would go into
    private(set) var dropTarget: FileNode?
    private var isAttached = false
    /// The scroller this view has lent to the model
    private var lent: UUID?
    /// Where the list was when the tree was last shown (`Workspace.treeScroll`), until there is room to scroll there
    private var scrollsTo: CGFloat?

    var look: TreeLook {
        didSet {
            guard isAttached, look != oldValue else { return }
            if look.icons !== oldValue.icons { followIcons() }
            refresh()
        }
    }

    init(workspace: Workspace, look: TreeLook) {
        self.workspace = workspace
        self.look = look
        super.init()
        view.controller = self
        view.drawsBackground = false
        view.hasVerticalScroller = true
        view.autohidesScrollers = true
        view.automaticallyAdjustsContentInsets = false
        // Some room above the first row and below the last, which scrolls with them
        view.contentInsets = NSEdgeInsets(top: Theme.Metrics.listInset, left: 0, bottom: Theme.Metrics.listInset, right: 0)
        view.horizontalScrollElasticity = .none
        // The scroll view takes the drops and not the table: a table that does scrolls at its edges by itself,
        // on top of what `TreeEdit` does, and marks the rows in its own way
        view.registerForDraggedTypes([.treeEntry])

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.headerView = nil
        table.style = .plain
        table.rowHeight = Theme.Metrics.rowHeight
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .none
        table.allowsTypeSelect = false
        table.refusesFirstResponder = true
        table.controller = self
        view.documentView = table
    }

    /// The view is about to be shown
    func attach() {
        isAttached = true
        scrollsTo = workspace.treeScroll
        table.delegate = self
        followRows()
        followShownFile()
        followIcons()
        // While an entry is dragged, the list scrolls when the drag is held at its upper or lower edge: the
        // model asks where the pointer is and says how far to scroll
        let scroller = TreeEdit.Scroller(pointer: { [weak view] in view?.pointer() },
                                         scroll: { [weak view] in view?.scroll(by: $0) },
                                         isDragging: { NSEvent.pressedMouseButtons & 1 != 0 })
        workspace.treeEdit.scroller = scroller
        lent = scroller.id
    }

    /// The view is gone (another panel or another project is shown, or the project is in another window now)
    func detach() {
        isAttached = false
        if workspace.treeEdit.scroller?.id == lent { workspace.treeEdit.scroller = nil }
        // Gone before it had its size: it never got to where it was to go
        workspace.treeScroll = scrollsTo ?? view.scrolled
    }

    /// The view has its size and the table its rows. At the top as well the list is put in its place: it does not
    /// always begin with the room above the first row by itself.
    fileprivate func laidOut() {
        guard let place = scrollsTo, view.contentView.bounds.height > 0 else { return }
        view.scroll(by: place - view.scrolled)
        scrollsTo = nil
    }

    // MARK: Following the model

    /// Each of these reads something of the model, shows it, and does so again after it has changed
    private func followRows() {
        guard isAttached else { return }
        let fresh = withObservationTracking { TreeRow.all(of: workspace) } onChange: { [weak self] in
            Task { @MainActor in self?.followRows() }
        }
        guard fresh != rows else { return }
        let change = TreeRow.change(from: rows, to: fresh)
        rows = fresh
        if table.dataSource == nil {
            // The first rows, which the table has to count before it is told of any change to them
            table.dataSource = self
            table.reloadData()
        } else if !change.removed.isEmpty || !change.inserted.isEmpty {
            table.beginUpdates()
            table.removeRows(at: change.removed, withAnimation: [])
            table.insertRows(at: change.inserted, withAnimation: [])
            table.endUpdates()
        }
        refresh()
    }

    private func followShownFile() {
        guard isAttached else { return }
        let path = withObservationTracking { workspace.shownTab?.url.path } onChange: { [weak self] in
            Task { @MainActor in self?.followShownFile() }
        }
        guard path != shownPath else { return }
        shownPath = path
        refresh()
    }

    /// The user's own icons changed. (An image that is still being read is waited for by the row that shows it.)
    private func followIcons() {
        guard isAttached, let icons = look.icons else { return }
        withObservationTracking { _ = icons.index } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.look.icons === icons else { return }
                self.followIcons()
                self.refresh()
            }
        }
    }

    /// Draws the rows in sight again
    private func refresh() {
        table.enumerateAvailableRowViews { view, index in
            guard rows.indices.contains(index) else { return }
            paint(view, rows[index])
            (view.view(atColumn: 0) as? any TreeCell)?.show(rows[index], look)
        }
    }

    private func paint(_ view: NSTableRowView, _ row: TreeRow) {
        let color: Color? = if row.content != .newEntry, row.node === dropTarget {
            look.theme.dropTarget
        } else if row.content != .newEntry, !row.node.isDirectory, row.node.url.path == shownPath {
            look.theme.rowSelection
        } else {
            nil
        }
        (view as? TreeRowView)?.mark = color.map { NSColor($0) }
    }

    // MARK: Table

    func numberOfRows(in table: NSTableView) -> Int { rows.count }

    func tableView(_ table: NSTableView, viewFor column: NSTableColumn?, row index: Int) -> NSView? {
        guard rows.indices.contains(index) else { return nil }
        let row = rows[index]
        guard row.content == .entry else { return NamingCell(workspace: workspace, row: row, look: look) }
        let cell = table.makeView(withIdentifier: EntryCell.identifier, owner: nil) as? EntryCell ?? EntryCell()
        cell.onPress = { [weak self] in self?.activate($0) }
        cell.show(row, look)
        return cell
    }

    func tableView(_ table: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        table.makeView(withIdentifier: TreeRowView.identifier, owner: nil) as? TreeRowView ?? TreeRowView()
    }

    func tableView(_ table: NSTableView, didAdd view: NSTableRowView, forRow index: Int) {
        if rows.indices.contains(index) { paint(view, rows[index]) }
    }

    func tableView(_ table: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    // MARK: Clicks

    /// The mouse button went down on the row and was let go in the same place. By then the row can be elsewhere:
    /// the press uses the name that was being typed, and the rows move. The row that was pressed is meant.
    /// Every click of a double click counts by itself.
    fileprivate func clicked(_ row: TreeRow) {
        if let now = rows.first(where: { $0.isSameRow(as: row) }) { activate(now) }
    }

    /// Not while its name is typed: a click into the field must not open the file
    private func activate(_ row: TreeRow) {
        guard row.content == .entry, row.depth > 0 else { return }
        if row.node.isDirectory { row.node.setExpanded(!row.node.isExpanded) } else { workspace.open(row.node.url) }
    }

    fileprivate func row(at locationInWindow: CGPoint) -> TreeRow? { index(at: locationInWindow).map { rows[$0] } }

    fileprivate func index(at locationInWindow: CGPoint) -> Int? {
        let index = table.row(at: table.convert(locationInWindow, from: nil))
        return rows.indices.contains(index) ? index : nil
    }

    // MARK: Menu

    /// What can be done to an entry, on a secondary click. A new file or folder goes into the folder that was
    /// clicked, or next to the file that was clicked. On the empty part of the panel and on the row of the
    /// opened folder: what can be made in the opened folder itself.
    ///
    /// Every action carries the folder the tree showed when the menu was made: after a switch to another folder
    /// it does nothing.
    func menu(at locationInWindow: CGPoint) -> NSMenu? {
        guard let root = rows.first?.node else { return nil }
        let row = row(at: locationInWindow)
        return menu(for: row?.content == .entry ? row?.node ?? root : root, root: root)
    }

    private func menu(for node: FileNode, root: FileNode) -> NSMenu {
        let menu = NSMenu(), language = workspace.language, workspace = workspace
        let folder = node.isDirectory ? node.url : node.url.deletingLastPathComponent()
        func add(_ title: L10nKey, _ action: @escaping @MainActor () -> Void) {
            menu.addItem(ActionItem(L10n.string(title, language), action))
        }
        func begin(_ kind: TreeEdit.Kind) {
            // The field shows among the folder's entries: it has to be open
            if node.isDirectory { node.setExpanded(true) }
            workspace.treeEdit.begin(kind, at: folder, drawnFor: root.url)
        }
        func copy(_ text: String) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        add(.newFile) { begin(.newFile) }
        add(.newFolder) { begin(.newFolder) }
        if node !== root {
            menu.addItem(.separator())
            add(.rename) { workspace.treeEdit.begin(.rename, at: node.url, drawnFor: root.url) }
            add(.moveToTrash) { workspace.trash(node.url, drawnFor: root.url) }
        }
        menu.addItem(.separator())
        // Not for a link that leads to a folder either: in the tree that is no folder
        if !FilePath.isFolder(node.url) { add(.openInDefaultApp) { workspace.openInDefaultApp(node.url, drawnFor: root.url) } }
        add(.revealInFinder) { NSWorkspace.shared.activateFileViewerSelecting([node.url]) }
        add(.copyPath) { copy(node.url.path) }
        // Counted from the opened folder, which itself has no such path
        if node !== root, let relative = FilePath.relative(node.url, to: root.url) {
            add(.copyRelativePath) { copy(relative) }
        }
        return menu
    }

    // MARK: Dragging an entry onto a folder of the same tree

    /// What the drag of a row carries: nothing but a mark of its kind, so the entry cannot be dropped into a
    /// document. What is dragged is kept by `TreeEdit`, and the workspace moves it. nil for what cannot be
    /// dragged.
    func dragItem(for row: TreeRow) -> NSDraggingItem? {
        guard row.content == .entry, row.depth > 0, let index = rows.firstIndex(where: { $0.isSameRow(as: row) }) else { return nil }
        let mark = NSPasteboardItem()
        mark.setData(Data(), forType: .treeEntry)
        let item = NSDraggingItem(pasteboardWriter: mark)
        item.draggingFrame = table.rect(ofRow: index)
        let cell = table.view(atColumn: 0, row: index, makeIfNecessary: false) as? EntryCell
        item.imageComponentsProvider = { [weak cell] in cell?.draggingImageComponents ?? [] }
        return item
    }

    /// The mouse went down on the row and then moved
    fileprivate func dragged(_ row: TreeRow, with event: NSEvent) {
        guard let root = rows.first?.node, let item = dragItem(for: row) else { return }
        workspace.treeEdit.pickUp(row.node.url, drawnFor: root.url)
        table.beginDraggingSession(with: [item], event: event, source: self)
    }

    /// Within the app the entry can be moved; other apps (Finder) get nothing
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        Self.operations(in: context)
    }

    static func operations(in context: NSDraggingContext) -> NSDragOperation { context == .withinApplication ? .move : [] }

    /// Where the drag is now. Dropped on a folder it goes into the folder; dropped on a file, into the folder of
    /// the file; anywhere else, into the opened folder. Held over the arrow of a closed folder it opens the
    /// folder, to reach what is in it.
    func dragMoved(_ info: any NSDraggingInfo) -> NSDragOperation {
        guard isOwn(info) else { return [] }
        let row = row(at: info.draggingLocation).flatMap { $0.depth > 0 && $0.node.isDirectory && $0.content != .newEntry ? $0 : nil }
        setDropTarget(row?.node)
        let x = table.convert(info.draggingLocation, from: nil).x
        workspace.treeEdit.hold(overArrowOf: row.flatMap { TreeRow.isOverArrow(x: x, depth: $0.depth) ? $0.node : nil })
        return .move
    }

    func dragLeft() {
        setDropTarget(nil)
        workspace.treeEdit.hold(overArrowOf: nil)
    }

    func drop(_ info: any NSDraggingInfo) -> Bool {
        dragLeft()
        guard isOwn(info), let root = rows.first?.node else { return false }
        let node = row(at: info.draggingLocation)?.node ?? root
        let folder = node.isDirectory ? node.url : node.url.deletingLastPathComponent()
        // The move may put up an alert or a question: it is made after the drop has ended, not inside it
        Task { @MainActor [workspace] in workspace.treeEdit.putDown(into: folder) }
        return true
    }

    /// Nothing from outside is taken
    private func isOwn(_ info: any NSDraggingInfo) -> Bool { info.draggingSource as? FileTreeController === self }

    private func setDropTarget(_ node: FileNode?) {
        guard node !== dropTarget else { return }
        dropTarget = node
        refresh()
    }
}

extension NSPasteboard.PasteboardType {
    /// Declared in the bundle's Info.plist (scripts/bundle.sh)
    static let treeEntry = Self("org.tamucode.tree-entry")
}

/// The scroll view around the table. It takes the drops, and what is clicked below the last row.
final class FileTreeView: NSScrollView {
    fileprivate(set) weak var controller: FileTreeController?

    override func menu(for event: NSEvent) -> NSMenu? { controller?.menu(at: event.locationInWindow) }

    override func layout() {
        super.layout()
        controller?.laidOut()
    }

    override func draggingEntered(_ info: any NSDraggingInfo) -> NSDragOperation { controller?.dragMoved(info) ?? [] }
    override func draggingUpdated(_ info: any NSDraggingInfo) -> NSDragOperation { controller?.dragMoved(info) ?? [] }
    override func draggingExited(_ info: (any NSDraggingInfo)?) { controller?.dragLeft() }
    override func prepareForDragOperation(_ info: any NSDraggingInfo) -> Bool { true }
    override func performDragOperation(_ info: any NSDraggingInfo) -> Bool { controller?.drop(info) ?? false }

    /// Where the pointer is, measured from the upper left corner of the visible part, and that part's size.
    /// Asked of the window, not taken from events: during a drag the app receives none.
    fileprivate func pointer() -> (at: CGPoint, in: CGSize)? {
        guard let window else { return nil }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return (CGPoint(x: point.x, y: isFlipped ? point.y : bounds.height - point.y), bounds.size)
    }

    /// How far the list is scrolled down from its top, which is the room above the first row
    var scrolled: CGFloat { contentView.bounds.minY + contentInsets.top }

    /// Down by so many points (up when negative), and no farther than there is something to show
    func scroll(by distance: CGFloat) {
        let seen = contentView.bounds, start = -contentInsets.top
        let end = max((documentView?.frame.height ?? 0) + contentInsets.bottom - seen.height, start)
        let target = min(max(seen.minY + distance, start), end)
        guard target != seen.minY else { return }
        contentView.scroll(to: CGPoint(x: seen.minX, y: target))
        reflectScrolledClipView(contentView)
    }
}

/// The table. What the mouse does on it is worked out here, from the plain events of a view: the table's own
/// tracking sent no action for the events of a test, and what a click does could not be tested.
final class FileTable: NSTableView {
    fileprivate(set) weak var controller: FileTreeController?
    /// Where the mouse button went down, and on what, until it is let go or the drag begins
    private var pressed: (event: NSEvent, index: Int, row: TreeRow)?
    /// How far the mouse has to move, in points, before that is a drag and not a click
    static let dragDistance: CGFloat = 4

    /// The keyboard stays where it is: the tree has nothing to do with it
    override var acceptsFirstResponder: Bool { false }

    /// A click into the field a name is typed into belongs to the field, and not to the table first
    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool {
        (responder as? NSTextField)?.isEditable == true || responder is NSTextView
            || super.validateProposedFirstResponder(responder, for: event)
    }

    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect { rect(ofRow: row) }

    /// The mouse is the table's everywhere but in the row a name is typed into
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        var view: NSView? = hit
        while let here = view, here !== self {
            if here is NamingCell { return hit }
            view = here.superview
        }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        pressed = nil
        if event.modifierFlags.contains(.control), let menu = menu(for: event) {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        } else if let controller, let index = controller.index(at: event.locationInWindow) {
            pressed = (event, index, controller.rows[index])
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressed else { return }
        let from = pressed.event.locationInWindow, to = event.locationInWindow
        guard hypot(to.x - from.x, to.y - from.y) >= Self.dragDistance else { return }
        self.pressed = nil
        controller?.dragged(pressed.row, with: pressed.event)
    }

    override func mouseUp(with event: NSEvent) {
        guard let pressed else { return }
        self.pressed = nil
        if controller?.index(at: event.locationInWindow) == pressed.index { controller?.clicked(pressed.row) }
    }

    override func menu(for event: NSEvent) -> NSMenu? { enclosingScrollView?.menu(for: event) }
}

/// A menu item that runs a closure
private final class ActionItem: NSMenuItem {
    private let run: @MainActor () -> Void

    init(_ title: String, _ run: @escaping @MainActor () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(act), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not from a file") }

    @MainActor @objc private func act() { run() }
}

// MARK: - Cells

/// A row, with the mark behind it when it has one: inside the list's edges and with round corners, like the marks
/// of the other panels (`rowMark`). The view of the mark is made for a row that needs it, and nothing is drawn for
/// it: a row that draws its background keeps a bitmap of its whole size.
final class TreeRowView: NSTableRowView {
    static let identifier = NSUserInterfaceItemIdentifier("row")

    private final class Mark: NSView {
        var color = NSColor.clear { didSet { needsDisplay = true } }
        override var wantsUpdateLayer: Bool { true }

        // Called again for the other appearance as well
        override func updateLayer() {
            layer?.backgroundColor = color.cgColor
            layer?.cornerRadius = Theme.Metrics.rowCorner
            layer?.cornerCurve = .continuous
        }
    }

    private var markView: Mark?

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
    }

    required init?(coder: NSCoder) { nil }

    var mark: NSColor? {
        didSet {
            if let mark {
                let view = markView ?? Mark()
                if markView == nil {
                    view.wantsLayer = true
                    addSubview(view, positioned: .below, relativeTo: nil)
                    markView = view
                    needsLayout = true
                }
                view.color = mark
            }
            markView?.isHidden = mark == nil
        }
    }

    override func layout() {
        super.layout()
        markView?.frame = bounds.insetBy(dx: Theme.Metrics.listInset, dy: 0)
    }
}

@MainActor
private protocol TreeCell: NSView {
    func show(_ row: TreeRow, _ look: TreeLook)
}

/// An entry: the arrow of a folder, the icon and the name. For what differs from the last commit the name has a
/// color, and at the end of the row there is a letter, or a dot for a folder with such files in it.
final class EntryCell: NSTableCellView, TreeCell {
    static let identifier = NSUserInterfaceItemIdentifier("entry")
    var onPress: (TreeRow) -> Void = { _ in }
    private let arrow = NSImageView(), icon = NSImageView(), label = NSTextField(labelWithString: "")
    /// The letter or the dot; made for the first row that has one
    private(set) var changeLabel: NSTextField?
    private var row: TreeRow?

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        label.lineBreakMode = .byTruncatingTail
        for view in [arrow, icon, label] {
            view.setAccessibilityElement(false)
            addSubview(view)
        }
        // What a drag shows under the pointer is made of these two
        imageView = icon
        textField = label
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    func show(_ row: TreeRow, _ look: TreeLook) {
        self.row = row
        let name = row.node.url.lastPathComponent, isRoot = row.depth == 0
        arrow.isHidden = isRoot || !row.node.isDirectory
        if !arrow.isHidden {
            arrow.image = TreeArrow.image(open: row.isOpen)
            arrow.contentTintColor = NSColor(look.theme.textMuted)
        }
        icon.image = look.icon(row).map { NSImage(cgImage: $0, size: NSSize(width: IconBitmap.points, height: IconBitmap.points)) }
        label.stringValue = name
        label.font = isRoot ? Theme.Fonts.treeRoot : Theme.Fonts.treeRow
        label.textColor = NSColor(row.change.map(look.theme.change) ?? look.theme.text)
        icon.alphaValue = row.isIgnored ? look.theme.ignoredOpacity : 1
        label.alphaValue = icon.alphaValue
        showChange(row, look)
        setAccessibilityLabel(name)
        needsLayout = true
        waitForIcon(row, look)
    }

    private func showChange(_ row: TreeRow, _ look: TreeLook) {
        let sign = row.change.map { row.node.isDirectory ? "•" : $0.letter }
        if let sign, let change = row.change {
            let label = changeLabel ?? NSTextField(labelWithString: "")
            if changeLabel == nil {
                label.font = Theme.Fonts.treeChange
                label.setAccessibilityElement(false)
                addSubview(label)
                changeLabel = label
            }
            label.stringValue = sign
            label.textColor = NSColor(look.theme.change(change))
        }
        changeLabel?.isHidden = sign == nil
        setAccessibilityValue(sign)
    }

    /// The user's image for the row may still be on its way. Watched only then: what is watched is let go of
    /// when it changes, and an icon that is there would be watched once more by every row scrolled past.
    private func waitForIcon(_ row: TreeRow, _ look: TreeLook) {
        guard case .pending = look.chosenIcon(row) else { return }
        withObservationTracking { _ = look.chosenIcon(row) } onChange: { [weak self] in
            Task { @MainActor in
                // By now the cell may show another row
                if let self, self.row == row { self.show(row, look) }
            }
        }
    }

    override func layout() {
        super.layout()
        guard let row else { return }
        let side = IconBitmap.points, top = (bounds.height - side) / 2
        arrow.frame = CGRect(x: TreeRow.leading(depth: row.depth), y: 0, width: TreeRow.arrowWidth, height: bounds.height)
        icon.frame = CGRect(x: TreeRow.iconLeading(depth: row.depth), y: top, width: side, height: side)
        // A label insets its text by 2 points. Only as wide as the name, so that its bitmap is small.
        let left = icon.frame.maxX + TreeRow.gap - 2
        var right = bounds.width - Theme.Metrics.contentInset + 2
        if let changeLabel, !changeLabel.isHidden {
            changeLabel.sizeToFit()
            let size = changeLabel.frame.size
            changeLabel.frame.origin = CGPoint(x: right - size.width, y: ((bounds.height - size.height) / 2).rounded())
            right -= size.width
        }
        label.sizeToFit()
        label.frame = CGRect(x: left, y: top, width: min(label.frame.width, max(right - left, 0)), height: side)
    }

    override func accessibilityPerformPress() -> Bool {
        guard let row else { return false }
        onPress(row)
        return true
    }
}

/// The arrow of a folder, drawn here: a symbol of the system would leave its data in memory
@MainActor
enum TreeArrow {
    private static let opened = draw([(-3.6, -1.8), (0, 1.9), (3.6, -1.8)])
    private static let closed = draw([(-1.8, -3.6), (1.9, 0), (-1.8, 3.6)])

    static func image(open: Bool) -> NSImage { open ? opened : closed }

    /// A line through the points, which are measured from the middle of the row
    private static func draw(_ points: [(x: CGFloat, y: CGFloat)]) -> NSImage {
        let image = NSImage(size: NSSize(width: TreeRow.arrowWidth, height: Theme.Metrics.rowHeight), flipped: true) { rect in
            let path = NSBezierPath()
            for (index, point) in points.enumerated() {
                let point = CGPoint(x: rect.midX + point.x, y: rect.midY + point.y)
                if index == 0 { path.move(to: point) } else { path.line(to: point) }
            }
            path.lineWidth = 1.3
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// The row a name is typed into. The table does not use it again for another row.
private final class NamingCell: NSTableCellView, TreeCell {
    private let workspace: Workspace
    private let host: NSHostingView<AnyView>

    init(workspace: Workspace, row: TreeRow, look: TreeLook) {
        self.workspace = workspace
        host = NSHostingView(rootView: Self.content(workspace, row, look))
        super.init(frame: .zero)
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.autoresizingMask = [.width, .height]
        addSubview(host)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ row: TreeRow, _ look: TreeLook) { host.rootView = Self.content(workspace, row, look) }

    private static func content(_ workspace: Workspace, _ row: TreeRow, _ look: TreeLook) -> AnyView {
        AnyView(NamingRow(row: row, workspace: workspace).environment(\.theme, look.theme).environment(\.icons, look.icons))
    }
}

/// A field for the name of an entry, with the icon the entry has or would have
private struct NamingRow: View {
    let row: TreeRow
    let workspace: Workspace
    @Environment(\.theme) private var theme

    var body: some View {
        let edit = workspace.treeEdit
        HStack(spacing: TreeRow.gap) {
            Image(nsImage: TreeArrow.image(open: row.isOpen))
                .foregroundStyle(theme.textMuted)
                .opacity(row.content == .renamed && row.node.isDirectory ? 1 : 0)
            Group {
                if row.content == .newEntry {
                    if edit.draft?.kind == .newFolder { TreeFolderIcon(name: edit.text, isOpen: false) } else { FileIcon(name: edit.text) }
                } else if row.node.isDirectory {
                    TreeFolderIcon(name: row.node.url.lastPathComponent, isOpen: row.isOpen)
                } else {
                    FileIcon(name: row.node.url.lastPathComponent, path: row.node.url.path)
                }
            }
            .opacity(row.isIgnored ? theme.ignoredOpacity : 1)
            NameField(workspace: workspace)
        }
        .padding(.leading, TreeRow.leading(depth: row.depth))
        .padding(.trailing, Theme.Metrics.listInset)
        .frame(height: Theme.Metrics.rowHeight)
    }
}

/// The field a name is typed into, in the file tree. Return uses the name and Esc gives it up. So does a click
/// elsewhere use it, as in Finder: with nothing typed that is giving up.
private struct NameField: View {
    let workspace: Workspace
    @Environment(\.theme) private var theme

    var body: some View {
        let edit = workspace.treeEdit
        @Bindable var bindable = edit
        // The name is used a moment later, not inside the field's own callback: using it can put up an alert
        // and takes the field out of the window
        // Every request says which draft this field shows: one that arrives late must not use or close the
        // name that is typed by then
        let draft = edit.draft
        FocusableTextField(text: $bindable.text, placeholder: "", wantsFocus: true, selectionOnFocus: edit.selection,
                           // A click on a row or a tab leaves the keyboard with the field: the name is used and
                           // the keyboard goes to the editor. A click that took the keyboard keeps it.
                           onOutsideClick: { edit.commit(of: draft, returningKeyboard: $0) },
                           onBlur: { edit.fieldLostKeyboard(draft) },
                           onCommand: { command in
            switch command {
            case .submit: Task { @MainActor in edit.commit(of: draft) }
            case .cancel: edit.cancel()
            case .up, .down: return false
            }
            return true
        })
        .frame(height: 16)
        .padding(.horizontal, 3)
        .background(RoundedRectangle(cornerRadius: 3).fill(theme.field))
        .overlay(RoundedRectangle(cornerRadius: 3).stroke(theme.accent, lineWidth: 1))
    }
}
