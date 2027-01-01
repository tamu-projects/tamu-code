import AppKit
import Testing
import TamuCore
@testable import TamuCode

/// The file tree as the sidebar shows it: a table in a window that is never on screen
@MainActor
@Suite struct FileTreeTests {
    /// What the tree asks git and the disk for, in the test's hands
    private final class Repository: @unchecked Sendable {
        private let lock = NSLock()
        private var paths: Set<String> = []
        private var files: [ChangedFile] = []
        var ignored: Set<String> {
            get { lock.withLock { paths } }
            set { lock.withLock { paths = newValue } }
        }
        var changes: [ChangedFile] {
            get { lock.withLock { files } }
            set { lock.withLock { files = newValue } }
        }
    }

    private final class Editor: EditorBridge {
        var hasFocus = false
        var selectedText: String?
        var focuses = 0
        func captureState() {}
        func hold(_ document: Document?, wraps: Bool) {}
        func letGo(of document: Document) {}
        func focus() { focuses += 1 }
        func reveal(_ document: Document, line: Int, column: Int, length: Int) {}
        func perform(_ command: CommandID) {}
    }

    /// The files that were handed to other apps: none is started
    @MainActor private final class Apps {
        var opened: [String] = []
    }

    @MainActor private final class Harness {
        let dir: TempDir
        let scratch: ScratchDefaults
        let repository = Repository()
        let editor = Editor()
        let apps = Apps()
        let workspace: Workspace
        let controller: FileTreeController
        let window: NSWindow

        init(icons: IconLibrary? = nil, _ files: [String] = ["a.txt", "b.txt", "lib/inner/c.txt", "lib/d.txt", "other/e.txt"]) throws {
            dir = try TempDir()
            for file in files { try dir.file(file) }
            scratch = try ScratchDefaults()
            var environment = WorkspaceEnvironment()
            environment.document = .quiet
            environment.sleep = { _ in }
            environment.readRepository = { [repository] root, _ in
                var snapshot = GitGraphModel.Snapshot()
                snapshot.topLevel = root
                snapshot.ignored = repository.ignored
                snapshot.changes = repository.changes
                return snapshot
            }
            environment.readChanges = { _ in [] }
            environment.relocateGit = { false }
            environment.trash = { _ in }
            environment.openInDefaultApp = { [apps] in apps.opened.append($0.lastPathComponent) }
            environment.watchesFiles = false
            workspace = Workspace(settings: AppSettings(defaults: scratch.defaults), keyBindings: KeyBindingStore(defaults: scratch.defaults),
                                  environment: environment)
            workspace.editor = editor
            workspace.openFolder(dir.url)
            controller = FileTreeController(workspace: workspace, look: TreeLook(theme: .provisional, icons: icons, light: true, scale: 2))
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 220), styleMask: [.titled], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentView = controller.view
            controller.attach()
            layout()
        }

        func layout() { controller.view.layoutSubtreeIfNeeded() }

        /// The rows as the table has them: the name, or what is typed, after two spaces for each level
        var shown: [String] {
            layout()
            return (0..<controller.table.numberOfRows).map { index in
                let row = controller.rows[index]
                let name = switch row.content {
                case .entry: row.depth == 0 ? "/" : row.node.url.lastPathComponent
                case .renamed: "[\(row.node.url.lastPathComponent)]"
                case .newEntry: "[]"
                }
                return String(repeating: "  ", count: row.depth) + name
            }
        }

        func index(_ name: String) throws -> Int {
            try #require(controller.rows.firstIndex { $0.content != .newEntry && $0.node.url.lastPathComponent == name })
        }

        func node(_ name: String) throws -> FileNode { controller.rows[try index(name)].node }

        /// A point of a row, in the window
        func point(_ name: String, x: CGFloat = 100) throws -> CGPoint {
            layout()
            let rect = controller.table.rect(ofRow: try index(name))
            return controller.table.convert(CGPoint(x: x, y: rect.midY), to: nil)
        }

        /// Below the last row
        func emptyPoint() -> CGPoint {
            layout()
            return controller.view.convert(CGPoint(x: 100, y: controller.view.isFlipped ? controller.view.bounds.height - 5 : 5), to: nil)
        }

        func cell(_ name: String) throws -> EntryCell {
            layout()
            return try #require(controller.table.view(atColumn: 0, row: try index(name), makeIfNecessary: true) as? EntryCell)
        }

        func mark(_ name: String) throws -> NSColor? {
            try #require(controller.table.rowView(atRow: try index(name), makeIfNecessary: true) as? TreeRowView).mark
        }

        /// Presses and lets go of the mouse button on whatever view is there
        func click(_ point: CGPoint, movingTo end: CGPoint? = nil, count: Int = 1, meanwhile: () async throws -> Void = {}) async throws {
            func event(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
                try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: count, pressure: 1))
            }
            // The window sends all of a press to the view the button went down on
            let target = try #require(window.contentView?.superview?.hitTest(point))
            target.mouseDown(with: try event(.leftMouseDown, at: point))
            try await meanwhile()
            if let end { target.mouseDragged(with: try event(.leftMouseDragged, at: end)) }
            target.mouseUp(with: try event(.leftMouseUp, at: end ?? point))
        }

        func menu(_ point: CGPoint) throws -> NSMenu {
            let event = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0,
                                                        windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            return try #require(controller.table.menu(for: event))
        }

        func choose(_ title: L10nKey, _ menu: NSMenu) throws {
            let index = menu.indexOfItem(withTitle: L10n.string(title, workspace.language))
            try #require(index >= 0)
            menu.performActionForItem(at: index)
        }

        /// The field a name is typed into, when there is one
        var field: NSTextField? {
            func find(_ view: NSView) -> NSTextField? {
                if let field = view as? FocusableTextField.Field { return field }
                for child in view.subviews { if let field = find(child) { return field } }
                return nil
            }
            return find(controller.table)
        }

        /// Until the field has the keyboard
        func fieldReady() async throws -> NSTextField {
            try await settle { self.layout(); return self.field?.currentEditor() != nil }
            return try #require(field)
        }
    }

    // MARK: - Rows

    @Test func theRowsFollowTheTree() async throws {
        let h = try Harness()
        #expect(h.shown == ["/", "  lib", "  other", "  a.txt", "  b.txt"])
        try h.node("lib").setExpanded(true)
        try await drain { h.controller.rows.count == 7 }
        #expect(h.shown == ["/", "  lib", "    inner", "    d.txt", "  other", "  a.txt", "  b.txt"])
        // Something came and something went, at two ends of the list
        try h.dir.file("lib/inner2/x")
        try FileManager.default.removeItem(at: h.dir.path("b.txt"))
        h.workspace.fileTree?.reloadLoaded(in: [h.dir.url.path, h.dir.path("lib").path])
        try await drain { h.controller.rows.contains { $0.node.url.lastPathComponent == "inner2" } }
        #expect(h.shown == ["/", "  lib", "    inner", "    inner2", "    d.txt", "  other", "  a.txt"])
        try h.node("lib").setExpanded(false)
        try await drain { h.controller.rows.count == 4 }
        #expect(h.shown == ["/", "  lib", "  other", "  a.txt"])
        // The cells say the same as the rows
        for name in ["lib", "other", "a.txt"] { #expect(try h.cell(name).textField?.stringValue == name) }
        // Another folder
        let other = try TempDir()
        try other.file("z.txt")
        h.workspace.openFolder(other.url)
        try await drain { h.controller.rows.count == 2 }
        #expect(h.shown == ["/", "  z.txt"])
    }

    @Test func theTableTakesTheChangesInOnePieceEach() {
        let dir = FileNode(url: URL(fileURLWithPath: "/w"), isDirectory: true)
        let nodes = (0..<8).map { FileNode(url: URL(fileURLWithPath: "/w/\($0)"), isDirectory: false) }
        func rows(_ indexes: [Int], field: Int? = nil) -> [TreeRow] {
            var rows = indexes.map { TreeRow(node: nodes[$0], content: .entry, depth: 1) }
            if let field { rows.insert(TreeRow(node: dir, content: .newEntry, depth: 1), at: field) }
            return rows
        }
        func check(_ old: [TreeRow], _ new: [TreeRow], removed: [Int], inserted: [Int]) {
            let change = TreeRow.change(from: old, to: new)
            #expect(change.removed == IndexSet(removed) && change.inserted == IndexSet(inserted))
            var made = old
            for index in change.removed.reversed() { made.remove(at: index) }
            for index in change.inserted { made.insert(new[index], at: index) }
            #expect(made == new)
        }
        check(rows([0, 1, 2]), rows([0, 1, 2]), removed: [], inserted: [])
        check([], rows([0, 1]), removed: [], inserted: [0, 1])
        check(rows([0, 1]), [], removed: [0, 1], inserted: [])
        check(rows([0, 1, 2]), rows([0, 3, 4, 1, 2]), removed: [], inserted: [1, 2])
        check(rows([0, 3, 4, 1, 2]), rows([0, 1, 2]), removed: [1, 2], inserted: [])
        check(rows([0, 1, 2, 3]), rows([0, 4, 2, 5, 3]), removed: [1, 2], inserted: [1, 2, 3])
        // The row of the field stays when things change before and after it
        check(rows([0, 1, 2, 3], field: 2), rows([4, 1, 2, 5, 3], field: 2), removed: [0], inserted: [0, 4])
        check(rows([0, 1], field: 1), rows([0, 1]), removed: [1], inserted: [])
        // The same row twice in a list cannot be counted twice from both ends
        check(rows([0, 0, 0]), rows([0]), removed: [1, 2], inserted: [])
    }

    @Test func whatGitIgnoresIsFaintWithEverythingInIt() async throws {
        let h = try Harness()
        h.repository.ignored = [h.dir.path("lib").path, h.dir.path("b.txt").path]
        try h.node("lib").setExpanded(true)
        h.workspace.git.reload(root: h.dir.url)
        try await drain { h.controller.rows.contains(where: \.isIgnored) }
        #expect(h.controller.rows.filter(\.isIgnored).map(\.node.url.lastPathComponent) == ["lib", "inner", "d.txt", "b.txt"])
        #expect(try h.cell("d.txt").textField?.alphaValue == CGFloat(Theme.provisional.ignoredOpacity))
        #expect(try h.cell("a.txt").textField?.alphaValue == 1)
    }

    @Test func whatDiffersFromTheLastCommitHasItsColorAndItsLetter() async throws {
        let h = try Harness()
        let theme = Theme.provisional
        h.repository.changes = [ChangedFile(path: "a.txt", status: .modified), ChangedFile(path: "lib/inner/c.txt", status: .untracked),
                                ChangedFile(path: "other/gone.txt", status: .deleted)]
        try h.node("lib").setExpanded(true)
        h.workspace.git.reload(root: h.dir.url)
        try await drain { h.controller.rows.contains { $0.change != nil } }
        func look(_ name: String) throws -> (sign: String?, color: NSColor?) {
            let cell = try h.cell(name), label = cell.changeLabel
            #expect(cell.accessibilityValue() as? String == (label?.isHidden == false ? label?.stringValue : nil))
            return (label?.isHidden == false ? label?.stringValue : nil, cell.textField?.textColor)
        }
        let plain = NSColor(theme.text), modified = NSColor(theme.changeModified), new = NSColor(theme.changeNew)
        #expect(try look("a.txt") == ("M", modified))
        // The folders on the way to a file, open or closed; a file that is gone counts for its folder
        #expect(try look("lib") == ("•", new))
        #expect(try look("inner") == ("•", new))
        #expect(try look("other") == ("•", modified))
        #expect(try look("b.txt") == (nil, plain))
        #expect(try look("d.txt") == (nil, plain))
        #expect(h.controller.rows[0].change == nil) // the opened folder says nothing
        try h.node("inner").setExpanded(true)
        try await drain { h.controller.rows.contains { $0.node.url.lastPathComponent == "c.txt" } }
        #expect(try look("c.txt") == ("U", new))
        // The letter ends where the content of the sidebar does, and the name before it
        let cell = try h.cell("c.txt")
        cell.layoutSubtreeIfNeeded()
        let letter = try #require(cell.changeLabel?.frame), name = try #require(cell.textField?.frame)
        #expect(letter.maxX == cell.bounds.width - Theme.Metrics.contentInset + 2 && name.maxX <= letter.minX)

        // Committed: the same cells are plain again
        h.repository.changes = []
        h.workspace.git.refresh()
        try await drain { !h.controller.rows.contains { $0.change != nil } }
        for name in ["a.txt", "lib", "inner", "c.txt", "other"] { #expect(try look(name) == (nil, plain)) }
    }

    @Test func theFileInFrontOfTheUserIsMarked() async throws {
        let h = try Harness()
        let marked = NSColor(Theme.provisional.rowSelection)
        h.workspace.open(h.dir.path("a.txt"))
        try await drain { (try? h.mark("a.txt")) == marked }
        h.workspace.open(h.dir.path("b.txt"))
        try await drain { (try? h.mark("b.txt")) == marked }
        #expect(try h.mark("a.txt") == nil)
    }

    /// The user's image arrives after the row was drawn
    @Test func aRowTakesTheUsersIconWhenItHasBeenRead() async throws {
        let vault = try TempDir(), source = try TempDir()
        let store = IconStore(directory: vault.path("Icons"))
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"><rect width="16" height="16" fill="red"/></svg>"#
        #expect(store.add(.fileExtension, "txt", image: try source.file("t.svg", svg)).failure == nil)
        let draws = Gate<IconBitmap.Drawn?>()
        var environment = IconLibrary.Environment()
        environment.work = { $0() }
        environment.draw = { _ in await draws.wait() }
        let icons = IconLibrary(store: store, environment: environment)
        let h = try Harness(icons: icons)
        #expect(try h.cell("a.txt").imageView?.image != nil)
        icons.load()
        try await drain { draws.arrivals == 1 }
        // Known, and not here yet: nothing shows, not another icon
        try await drain { (try? h.cell("a.txt"))?.imageView?.image == nil }
        draws.release(0, IconBitmap.draw(source.path("t.svg"), program: builtProgram))
        try await drain { (try? h.cell("a.txt"))?.imageView?.image != nil && (try? h.cell("b.txt"))?.imageView?.image != nil }
    }

    // MARK: - Clicks

    @Test func aClickOpensAFileAndOpensAndClosesAFolder() async throws {
        let h = try Harness()
        try await h.click(try h.point("a.txt"))
        #expect(h.workspace.activeTab?.name == "a.txt")
        try await h.click(try h.point("lib"))
        #expect(try h.node("lib").isExpanded)
        try await drain { h.controller.rows.count == 7 }
        // The second click of a double click is a click like the first
        try await h.click(try h.point("lib"), count: 2)
        #expect(try !h.node("lib").isExpanded)
        try await h.click(try h.point("lib"), count: 3)
        #expect(try h.node("lib").isExpanded)
        // On the arrow as well
        try await h.click(try h.point("other", x: 12))
        #expect(try h.node("other").isExpanded)
        // The opened folder and the empty part of the list take none
        let count = h.workspace.tabs.count
        try await h.click(try h.point(h.dir.url.lastPathComponent))
        try await h.click(h.emptyPoint())
        #expect(h.workspace.fileTree?.isExpanded == true)
        #expect(h.workspace.tabs.count == count)
        // Moved a little it is still a click; let go on another row it is none
        let b = try h.point("b.txt")
        try await h.click(b, movingTo: CGPoint(x: b.x + 2, y: b.y - 2))
        #expect(h.workspace.activeTab?.name == "b.txt")
        // (The opened folder cannot be dragged, so no drag begins here)
        try await h.click(try h.point(h.dir.url.lastPathComponent), movingTo: try h.point("a.txt"))
        #expect(h.workspace.activeTab?.name == "b.txt")
        h.workspace.open(h.dir.path("a.txt"))
        // The keyboard stays where it was
        #expect(h.window.firstResponder === h.window)
        // As a screen reader presses it
        #expect(try h.cell("b.txt").accessibilityPerformPress())
        #expect(h.workspace.activeTab?.name == "b.txt")
    }

    /// The press outside the field uses the name, and the rows move before the button is let go
    @Test func aClickMeansTheRowThatWasPressed() async throws {
        let h = try Harness()
        try h.choose(.newFile, try h.menu(try h.point("a.txt")))
        _ = try await h.fieldReady()
        #expect(h.shown.firstIndex(of: "  a.txt") == 4)
        try await h.click(try h.point("a.txt")) {
            h.workspace.treeEdit.cancel()
            try await drain { h.controller.rows.count == 5 }
        }
        #expect(h.shown.firstIndex(of: "  a.txt") == 3)
        #expect(h.workspace.activeTab?.name == "a.txt")
        // Gone meanwhile: nothing opens in its place
        try await h.click(try h.point("b.txt")) {
            try FileManager.default.removeItem(at: h.dir.path("b.txt"))
            h.workspace.fileTree?.reloadLoaded(in: [h.dir.url.path])
            try await drain { h.controller.rows.count == 4 }
        }
        #expect(h.workspace.tabs.count == 1)
    }

    @Test func theRowsAreAsWideAsTheSidebar() throws {
        let h = try Harness()
        for width in [240, 400, 180] as [CGFloat] {
            h.window.setContentSize(NSSize(width: width, height: 220))
            #expect(try h.cell("a.txt").frame.width == width)
            #expect(h.controller.table.frame.width == width)
        }
    }

    // MARK: - The menu

    @Test func theMenuIsAboutTheRowThatWasClicked() async throws {
        let h = try Harness()
        func titles(_ menu: NSMenu) -> [String] { menu.items.map { $0.isSeparatorItem ? "-" : $0.title } }
        func names(_ keys: [L10nKey?]) -> [String] { keys.map { $0.map { L10n.string($0, h.workspace.language) } ?? "-" } }
        let file = names([.newFile, .newFolder, nil, .rename, .moveToTrash, nil, .openInDefaultApp, .revealInFinder, .copyPath, .copyRelativePath])
        let folder = names([.newFile, .newFolder, nil, .rename, .moveToTrash, nil, .revealInFinder, .copyPath, .copyRelativePath])
        let root = names([.newFile, .newFolder, nil, .revealInFinder, .copyPath])
        #expect(titles(try h.menu(try h.point("a.txt"))) == file)
        #expect(titles(try h.menu(try h.point("lib"))) == folder)
        #expect(titles(try h.menu(try h.point(h.dir.url.lastPathComponent))) == root)
        #expect(titles(try h.menu(h.emptyPoint())) == root)

        // A new file next to a file, a new folder in a folder, which opens
        try h.choose(.newFile, try h.menu(try h.point("a.txt")))
        #expect(h.workspace.treeEdit.draft == TreeEdit.Draft(kind: .newFile, target: h.dir.url, root: h.dir.url))
        try await drain { h.controller.rows.contains { $0.content == .newEntry } }
        #expect(h.shown == ["/", "  []", "  lib", "  other", "  a.txt", "  b.txt"])
        h.workspace.treeEdit.cancel()
        try h.choose(.newFolder, try h.menu(try h.point("lib")))
        try await drain { h.controller.rows.count == 8 }
        #expect(h.shown == ["/", "  lib", "    []", "    inner", "    d.txt", "  other", "  a.txt", "  b.txt"])
    }

    @Test func theMenuOpensTheFileInItsDefaultApp() async throws {
        let h = try Harness()
        try h.choose(.openInDefaultApp, try h.menu(try h.point("b.txt")))
        try await drain { !h.apps.opened.isEmpty }
        #expect(h.apps.opened == ["b.txt"])
        #expect(h.workspace.tabs.isEmpty)
        // A link that leads to a folder is no file, though the tree shows it among them
        try h.dir.link("link", to: "lib")
        h.workspace.fileTree?.reloadLoaded(in: [h.dir.url.path])
        try await drain { h.controller.rows.contains { $0.node.url.lastPathComponent == "link" } }
        let titles = try h.menu(try h.point("link")).items.map(\.title)
        #expect(!titles.contains(L10n.string(.openInDefaultApp, h.workspace.language)))
        #expect(titles.contains(L10n.string(.revealInFinder, h.workspace.language)))
    }

    @Test func aMenuOfThePreviousFolderDoesNothing() async throws {
        let h = try Harness()
        let menu = try h.menu(try h.point("a.txt"))
        let other = try TempDir()
        h.workspace.openFolder(other.url)
        try h.choose(.moveToTrash, menu)
        try h.choose(.openInDefaultApp, menu)
        try h.choose(.newFile, menu)
        h.workspace.treeEdit.text = "made.txt"
        h.workspace.treeEdit.commit()
        await drain()
        #expect(h.apps.opened.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: h.dir.path("made.txt").path))
        #expect(!FileManager.default.fileExists(atPath: other.path("made.txt").path))
    }

    // MARK: - Typing a name

    /// The field would lose the keyboard with its row, and the half-typed name would be used
    @Test func theFieldKeepsTheKeyboardWhileTheTreeChangesAroundIt() async throws {
        let h = try Harness()
        try h.choose(.rename, try h.menu(try h.point("a.txt")))
        let field = try await h.fieldReady()
        // The name without its extension is selected
        #expect(field.currentEditor()?.selectedRange == NSRange(location: 0, length: 1))
        #expect(h.shown.contains("  [a.txt]"))
        field.currentEditor()?.insertText("half")
        try h.dir.file("0-first.txt")
        try h.dir.file("zz-last.txt")
        try h.dir.folder("aaa")
        h.workspace.fileTree?.reloadLoaded(in: [h.dir.url.path])
        try h.node("lib").setExpanded(true)
        h.repository.ignored = [h.dir.path("b.txt").path]
        h.workspace.git.reload(root: h.dir.url)
        try await drain { h.controller.rows.count == 10 && h.controller.rows.contains(where: \.isIgnored) }
        await drain()
        #expect(h.shown == ["/", "  aaa", "  lib", "    inner", "    d.txt", "  other", "  0-first.txt", "  [a.txt]", "  b.txt", "  zz-last.txt"])
        #expect(h.field === field)
        #expect(field.currentEditor() != nil)
        #expect(h.workspace.treeEdit.text == "half.txt")
        #expect(FileManager.default.fileExists(atPath: h.dir.path("a.txt").path))
        // Return uses it, and the keyboard goes to the editor
        field.currentEditor()?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await drain { h.workspace.treeEdit.draft == nil }
        #expect(FileManager.default.fileExists(atPath: h.dir.path("half.txt").path))
        #expect(h.editor.focuses == 1)
        try await drain { h.controller.rows.contains { $0.node.url.lastPathComponent == "half.txt" } }
        #expect(h.controller.rows.allSatisfy { $0.content == .entry })
        #expect(h.field == nil)
    }

    @Test func aClickIntoTheFieldStaysInTheField() async throws {
        let h = try Harness()
        try h.choose(.rename, try h.menu(try h.point("a.txt")))
        let field = try await h.fieldReady()
        let point = field.convert(CGPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil)
        let hit = try #require(h.window.contentView?.superview?.hitTest(point))
        #expect(hit === field || hit.isDescendant(of: field))
        // The editor has no background of its own, which would show around the field
        #expect(field.currentEditor()?.drawsBackground == false)
        // Next to the field, in the same row, nothing opens
        try await h.click(try h.point("a.txt", x: 30))
        #expect(h.workspace.tabs.isEmpty)
        // Esc gives it up
        field.currentEditor()?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(h.workspace.treeEdit.draft == nil)
        try await drain { h.controller.rows.allSatisfy { $0.content == .entry } }
        #expect(h.field == nil)
        #expect(FileManager.default.fileExists(atPath: h.dir.path("a.txt").path))
    }

    // MARK: - Dragging

    /// A drag as the views see it
    private final class Drag: NSObject, NSDraggingInfo {
        var draggingLocation = NSPoint.zero
        var draggingSource: Any?
        var draggingDestinationWindow: NSWindow? { nil }
        var draggingSourceOperationMask: NSDragOperation { .move }
        var draggedImageLocation: NSPoint { .zero }
        var draggedImage: NSImage? { nil }
        var draggingPasteboard: NSPasteboard { NSPasteboard(name: .drag) }
        var draggingSequenceNumber: Int { 1 }
        var draggingFormation = NSDraggingFormation.default
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 1
        var springLoadingHighlight: NSSpringLoadingHighlight { .none }
        func slideDraggedImage(to screenPoint: NSPoint) {}
        func resetSpringLoading() {}
        func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                                    searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    }

    private func pickUp(_ name: String, _ h: Harness) throws -> Drag {
        let index = try h.index(name)
        let item = try #require(h.controller.dragItem(for: h.controller.rows[index]))
        #expect(item.draggingFrame == h.controller.table.rect(ofRow: index))
        let mark = try #require(item.item as? NSPasteboardItem)
        // A mark of its kind and nothing else: no path, no text
        #expect(mark.types == [.treeEntry])
        h.workspace.treeEdit.pickUp(h.controller.rows[index].node.url, drawnFor: h.dir.url)
        let drag = Drag()
        drag.draggingSource = h.controller
        return drag
    }

    @Test func aDraggedEntryGoesWhereItIsDropped() async throws {
        let h = try Harness()
        let target = NSColor(Theme.provisional.dropTarget)
        func drop(_ name: String, at point: CGPoint) async throws {
            let drag = try pickUp(name, h)
            drag.draggingLocation = point
            #expect(h.controller.view.draggingEntered(drag) == .move)
            #expect(h.controller.view.performDragOperation(drag))
            #expect(h.controller.dropTarget == nil)
            await drain()
        }
        // Over a folder the folder is marked, over a file nothing is
        let drag = try pickUp("a.txt", h)
        drag.draggingLocation = try h.point("lib")
        #expect(h.controller.view.draggingEntered(drag) == .move)
        #expect(try h.mark("lib") == target)
        drag.draggingLocation = try h.point("b.txt")
        #expect(h.controller.view.draggingUpdated(drag) == .move)
        #expect(h.controller.dropTarget == nil)
        #expect(try h.mark("lib") == nil)
        drag.draggingLocation = try h.point("lib")
        _ = h.controller.view.draggingUpdated(drag)
        h.controller.view.draggingExited(drag)
        #expect(h.controller.dropTarget == nil)

        try await drop("a.txt", at: try h.point("lib"))
        #expect(FileManager.default.fileExists(atPath: h.dir.path("lib/a.txt").path))
        // On a file: into the folder of the file
        try h.node("lib").setExpanded(true)
        try await drain { h.controller.rows.count == 7 }
        try await drop("b.txt", at: try h.point("d.txt"))
        #expect(FileManager.default.fileExists(atPath: h.dir.path("lib/b.txt").path))
        // On the empty part of the list, and on the opened folder: into the opened folder
        try await drain { h.controller.rows.contains { $0.node.url.lastPathComponent == "b.txt" && $0.depth == 2 } }
        try await drop("b.txt", at: h.emptyPoint())
        #expect(FileManager.default.fileExists(atPath: h.dir.path("b.txt").path))
        try await drain { h.controller.rows.contains { $0.node.url.lastPathComponent == "b.txt" && $0.depth == 1 } }
        try await drop("a.txt", at: try h.point(h.dir.url.lastPathComponent))
        #expect(FileManager.default.fileExists(atPath: h.dir.path("a.txt").path))
    }

    @Test func nothingFromOutsideTheTreeIsTakenAndTheOpenedFolderStays() async throws {
        let h = try Harness()
        let drag = try pickUp("a.txt", h)
        for source in [nil, h.controller.table, FileTreeController(workspace: h.workspace, look: h.controller.look)] as [NSObject?] {
            drag.draggingSource = source
            drag.draggingLocation = try h.point("lib")
            #expect(h.controller.view.draggingEntered(drag) == [])
            #expect(h.controller.dropTarget == nil)
            #expect(!h.controller.view.performDragOperation(drag))
        }
        await drain()
        #expect(FileManager.default.fileExists(atPath: h.dir.path("a.txt").path))
        #expect(h.controller.dragItem(for: h.controller.rows[0]) == nil)
        // The table must not take drops itself: it would scroll on its own
        #expect(h.controller.table.registeredDraggedTypes.isEmpty)
        // Other apps get nothing out of a drag from here
        #expect(FileTreeController.operations(in: .withinApplication) == .move)
        #expect(FileTreeController.operations(in: .outsideApplication) == [])
    }

    @Test func aDragHeldOverAnArrowOpensTheFolder() async throws {
        let h = try Harness()
        let waits = Gate<Void>()
        h.workspace.treeEdit.sleep = { if $0 == TreeEdit.openDelay { await waits.wait() } }
        let drag = try pickUp("a.txt", h)
        // On the name of the folder nothing waits
        drag.draggingLocation = try h.point("lib")
        _ = h.controller.view.draggingEntered(drag)
        await drain()
        #expect(waits.arrivals == 0)
        drag.draggingLocation = try h.point("lib", x: 12)
        _ = h.controller.view.draggingUpdated(drag)
        _ = h.controller.view.draggingUpdated(drag)
        try await drain { waits.arrivals == 1 }
        // Away and over another arrow: that one opens
        drag.draggingLocation = try h.point("other", x: 12)
        _ = h.controller.view.draggingUpdated(drag)
        try await drain { waits.arrivals == 2 }
        waits.release(0)
        waits.release(1)
        try await drain { h.controller.rows.contains { $0.node.url.lastPathComponent == "e.txt" } }
        #expect(try !h.node("lib").isExpanded)
    }

    @Test func theListScrollsNoFartherThanItsEnds() throws {
        let h = try Harness((0..<40).map { "file\($0).txt" })
        h.layout()
        // There is some room above the first row and below the last
        let clip = h.controller.view.contentView, room = Theme.Metrics.listInset
        let end = CGFloat(41) * Theme.Metrics.rowHeight + room - clip.bounds.height
        #expect(clip.bounds.minY == -room)
        h.workspace.treeEdit.scroller?.scroll(-10)
        #expect(clip.bounds.minY == -room)
        h.workspace.treeEdit.scroller?.scroll(30)
        #expect(clip.bounds.minY == 30 - room)
        h.workspace.treeEdit.scroller?.scroll(10_000)
        #expect(clip.bounds.minY == end)
        #expect(try #require(h.workspace.treeEdit.scroller?.pointer()).in.height == clip.bounds.height)
        h.controller.detach()
        #expect(h.workspace.treeEdit.scroller == nil)
    }

    /// The view goes away with its panel or its project, and is made anew when that is shown again
    @Test func theListComesBackWhereItWas() throws {
        let h = try Harness((0..<40).map { "file\($0).txt" })
        h.layout()
        h.workspace.treeEdit.scroller?.scroll(90)
        h.controller.detach()
        func shown() -> CGFloat {
            let again = FileTreeController(workspace: h.workspace, look: h.controller.look)
            again.attach()
            h.window.contentView = again.view
            again.view.layoutSubtreeIfNeeded()
            defer { again.detach() }
            return again.view.scrolled
        }
        #expect(shown() == 90)
        // Another folder begins at the top
        let other = try TempDir()
        for i in 0..<40 { try other.file("other\(i).txt") }
        h.workspace.openFolder(other.url)
        #expect(shown() == 0)
    }
}
