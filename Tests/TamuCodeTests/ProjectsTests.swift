import AppKit
import class SwiftUI.NSHostingView
import Testing
import TamuCore
@testable import TamuCode

/// A window with several projects in it. `workspace` of the harness is the first of them.
@MainActor
private extension WorkspaceHarness {
    var projectNames: [String] { projects.list.map(projects.name) }

    /// Opens a folder as another project and shows it
    func openProject(_ folder: URL) -> Workspace {
        #expect(projects.open(folder))
        return projects.workspace
    }

    func project(of workspace: Workspace) throws -> Project {
        try #require(projects.list.first { $0.workspace === workspace })
    }
}

@MainActor
@Suite struct ProjectsTests {
    @Test func anotherFolderIsAnotherProject() throws {
        let h = try WorkspaceHarness(folder: false)
        let other = try TempDir()
        // The blank project the window begins with takes the first folder
        h.prompts.folder = h.dir.url
        h.workspace.perform(.openFolder)
        #expect(h.projects.workspace === h.workspace)
        #expect(h.projects.list.count == 1)
        let tab = try h.open("a.txt")

        h.prompts.folder = other.url
        h.workspace.perform(.openFolder)
        #expect(h.projects.list.count == 2)
        #expect(h.projects.workspace !== h.workspace)
        #expect(h.projects.workspace.rootURL == other.url)
        #expect(h.projectNames == [h.dir.url.lastPathComponent, other.url.lastPathComponent])
        #expect(h.workspace.tabs.first === tab)

        // A folder that is open already is shown, however it is written
        let links = try TempDir()
        #expect(h.projects.open(try links.link("alias", to: h.dir.url.path)))
        #expect(h.projects.workspace === h.workspace)
        #expect(h.projects.list.count == 2)
        // The panel was cancelled
        h.prompts.folder = nil
        h.workspace.perform(.openFolder)
        #expect(h.projects.list.count == 2)
    }

    @Test func goingAwayAndComingBackLosesNothing() throws {
        let h = try WorkspaceHarness()
        let other = try TempDir()
        let a = try h.open("a.txt", "text\n")
        try h.open("b.txt")
        h.workspace.activate(a)
        h.type("mine ", in: a)
        a.document?.savedSelection = NSRange(location: 3, length: 1)
        a.document?.undoManager.registerUndo(withTarget: h.editor) { _ in }
        h.workspace.panel = .search
        h.workspace.search.query = "word"
        let captures = h.editor.captures

        let second = h.openProject(other.url)
        #expect(h.editor.captures > captures) // the cursor was noted before the editor shows another text
        #expect(second.panel == .explorer && second.search.query.isEmpty)
        second.sidebarVisible = false
        #expect(try h.projects.show(h.project(of: h.workspace)))
        #expect(h.workspace.activeTab === a)
        #expect(a.isDirty)
        #expect(a.document?.storage.string == "mine text\n")
        #expect(a.document?.savedSelection == NSRange(location: 3, length: 1))
        #expect(a.document?.undoManager.canUndo == true)
        #expect(h.workspace.panel == .search && h.workspace.search.query == "word")
        #expect(h.workspace.sidebarVisible)
        #expect(h.prompts.askedToSave.isEmpty)
        #expect(try h.dir.read("a.txt") == "text\n")
    }

    /// Files that were opened without a folder are a project too: a folder that is opened then closes none of
    /// them
    @Test func filesWithoutAFolderKeepTheirPlace() throws {
        let h = try WorkspaceHarness(folder: false)
        let alone = h.workspace.open(try h.dir.file("alone.txt"))
        let other = try TempDir()
        let second = h.openProject(other.url)
        #expect(h.projectNames == ["No Folder", other.url.lastPathComponent])
        #expect(h.workspace.tabs.first === alone)
        // Without its last file nothing is left of it, and it goes away when it is left
        #expect(try h.projects.show(h.project(of: h.workspace)))
        h.workspace.perform(.closeTab)
        #expect(h.projects.list.count == 2)
        #expect(try h.projects.show(h.project(of: second)))
        #expect(h.projectNames == [other.url.lastPathComponent])
    }

    /// A project behind has no part in where typing goes, nor in what the editor shows
    @Test func onlyTheProjectInFrontActsOnTheEditor() throws {
        let h = try WorkspaceHarness()
        try h.open("a.txt", "one\ntwo\n")
        let other = try TempDir()
        _ = h.openProject(other.url)
        let focuses = h.editor.focuses
        #expect(!h.workspace.canPerform(.moveLineUp))
        h.workspace.perform(.find)
        h.workspace.open(h.dir.path("a.txt"), line: 2)
        h.workspace.treeEditEnded()
        h.workspace.paletteDismissed()
        #expect(h.editor.performed.isEmpty)
        #expect(h.editor.revealed.isEmpty)
        #expect(h.editor.focuses == focuses)
        // Where it was to go is where it goes when the text is shown
        #expect(h.workspace.activeTab?.document?.pendingReveal?.line == 2)
        // What it closes is let go of all the same: the editor may still hold it
        h.workspace.closeAll()
        #expect(h.editor.letGo == ["a.txt"])
    }

    /// A name that is being typed is used, as when anything else is clicked, and in its own project
    @Test func aNameThatIsBeingTypedIsUsedWhenTheProjectIsLeft() throws {
        let h = try WorkspaceHarness()
        let other = try TempDir()
        h.workspace.treeEdit.begin(.newFile, at: h.dir.url, drawnFor: h.dir.url)
        h.workspace.treeEdit.text = "new.txt"
        h.workspace.perform(.commandPalette)
        let second = h.openProject(other.url)
        #expect(h.names == ["new.txt"])
        #expect(second.tabs.isEmpty)
        #expect(try h.dir.entries() == ["new.txt"])
        #expect(try other.entries().isEmpty)
        #expect(!h.workspace.palette.isPresented)
        #expect(h.projects.workspace === second)
    }

    /// The name that was being typed is used when the project is left, and using it can bring up a question,
    /// behind which Finder can open anything. One project is in front afterwards, and no folder has two.
    @Test func whatIsOpenedBehindAQuestionOnTheWayLeavesOneInFront() throws {
        for sameFolder in [false, true] {
            let h = try WorkspaceHarness()
            let folders = try [TempDir(), TempDir()]
            let second = h.openProject(folders[0].url)
            #expect(try h.projects.show(h.project(of: h.workspace)))
            h.type("x", in: try h.open("a.txt"))
            h.workspace.treeEdit.begin(.rename, at: h.dir.path("a.txt"), drawnFor: h.dir.url)
            h.workspace.treeEdit.text = "b.txt"
            let handedOver = folders[sameFolder ? 1 : 0].url
            h.prompts.whileAsking = { [projects = h.projects] _ in projects.openExternal([handedOver]) }
            #expect(h.projects.open(folders[1].url))
            #expect(h.prompts.askedToSave == ["a.txt"])
            #expect(h.projects.workspace.rootURL == folders[1].url)
            #expect(h.projects.list.compactMap(\.folder) == [h.dir.url] + folders.map(\.url))
            #expect(h.projects.list.compactMap(\.workspace).filter(\.isInFront).map(\.rootURL) == [folders[1].url])
            #expect(!second.isInFront)
        }
    }

    @Test func theNumberKeysGoToTheTabAtThatPlace() throws {
        let h = try WorkspaceHarness()
        let other = try TempDir()
        let dispatcher = ShortcutDispatcher(projects: h.projects)
        func press(_ digit: String, project: Bool = false) -> Bool {
            dispatcher.dispatch(KeyBinding(digit, project ? [.command, .option] : .command), isComposing: false)
        }
        let a = try h.open("a.txt"), b = try h.open("b.txt")
        #expect(press("1"))
        #expect(h.workspace.activeTab === a)
        #expect(press("2"))
        #expect(h.workspace.activeTab === b)
        // No tab there: the key is left alone
        #expect(!press("3") && !press("0"))
        #expect(!press("2", project: true))

        // From the diff to the tab it stands in for
        h.workspace.diff.show(DiffModel.Target(file: ChangedFile(path: "b.txt", status: .modified), source: .workTree,
                                               top: h.dir.url))
        h.workspace.activateDiff()
        #expect(press("2"))
        #expect(h.workspace.shownTab === b)

        // The files are those of the project in front; the projects have keys of their own
        let second = h.openProject(other.url)
        #expect(!press("1"))
        #expect(press("1", project: true))
        #expect(h.projects.workspace === h.workspace)
        #expect(press("2", project: true))
        #expect(h.projects.workspace === second)

        // A command the user gave the key to comes first, and the tab does not show the key
        let keys = h.workspace.keyBindings
        #expect(keys.tabKey(.project(0))?.display == "⌥⌘1")
        keys.set(KeyBinding("1", [.command, .option]), for: .toggleSidebar)
        #expect(keys.tabKey(.project(0)) == nil)
        #expect(press("1", project: true))
        #expect(h.projects.workspace === second)
        #expect(!second.sidebarVisible)
    }

    @Test func theProjectsShareTheirGrooveUntilItGetsTooNarrow() {
        let inset = 2 * Theme.Metrics.projectTabInset, space = Theme.Metrics.tabSpacing
        #expect(ProjectTabs.tabWidth(of: 2, in: 400 + inset + space) == 200)
        #expect(ProjectTabs.tabWidth(of: 4, in: 800 + inset + 3 * space) == 200)
        #expect(ProjectTabs.tabWidth(of: 9, in: 300) == Theme.Metrics.projectTabMinimum)
        // Before the row was laid out it has no width
        #expect(ProjectTabs.tabWidth(of: 2, in: 0) == Theme.Metrics.projectTabMinimum)
    }

    @Test func theKeysGoFromProjectToProjectAndCloseThem() throws {
        let h = try WorkspaceHarness()
        let folders = try [TempDir(), TempDir()]
        let dispatcher = ShortcutDispatcher(projects: h.projects)
        let next = KeyBinding("right", [.command, .option]), previous = KeyBinding("left", [.command, .option])
        // With one project there is nowhere to go, and the key is left alone
        #expect(!dispatcher.dispatch(next, isComposing: false))
        let all = [h.workspace] + folders.map { h.openProject($0.url) }
        #expect(dispatcher.dispatch(next, isComposing: false)) // past the last comes the first
        #expect(h.projects.workspace === all[0])
        #expect(dispatcher.dispatch(previous, isComposing: false))
        #expect(h.projects.workspace === all[2])
        #expect(dispatcher.dispatch(previous, isComposing: false))
        #expect(h.projects.workspace === all[1])
        // The other keys are about the project in front
        all[1].open(try folders[0].file("x.txt"))
        #expect(dispatcher.dispatch(KeyBinding("w"), isComposing: false))
        #expect(all[1].tabs.isEmpty)
        // With no file left ⌘W does nothing; the project has a key of its own
        #expect(!dispatcher.dispatch(KeyBinding("w"), isComposing: false))
        #expect(h.projects.list.count == 3)
        #expect(dispatcher.dispatch(KeyBinding("w", [.command, .shift]), isComposing: false))
        #expect(h.projects.workspace === all[2])
        #expect(h.projects.list.count == 2)
    }

    @Test func projectsAreMovedToAnotherPlace() throws {
        let h = try WorkspaceHarness()
        let folders = try [TempDir(), TempDir()]
        _ = folders.map { h.openProject($0.url) }
        let names = h.projectNames
        h.projects.move(h.projects.list[2], toPlaceOf: h.projects.list[0])
        #expect(h.projectNames == [names[2], names[0], names[1]])
        h.relaunch()
        #expect(h.projectNames == [names[2], names[0], names[1]])
        #expect(h.projects.workspace.rootURL == folders[1].url)
    }

    /// Finder, the Dock and `open -a`: a file opens in the project it belongs to
    @Test func whatIsHandedOverGoesToItsProject() throws {
        let h = try WorkspaceHarness()
        let other = try TempDir(), elsewhere = try TempDir()
        let tab = try h.open("a.txt")
        let inner = h.openProject(try h.dir.folder("inner"))
        h.projects.openExternal([other.url])
        let second = h.projects.workspace
        #expect(second.rootURL == other.url)

        h.projects.openExternal([h.dir.path("a.txt")])
        #expect(h.projects.workspace === h.workspace)
        #expect(h.workspace.activeTab === tab)
        #expect(h.names == ["a.txt"])
        // The innermost folder that holds it
        h.projects.openExternal([try h.dir.file("inner/deep.txt")])
        #expect(h.projects.workspace === inner)
        // One that belongs to none opens in the project in front, and is found there again
        let alone = try elsewhere.file("alone.txt")
        h.projects.openExternal([alone])
        #expect(inner.tabs.map(\.name) == ["deep.txt", "alone.txt"])
        #expect(try h.projects.show(h.project(of: second)))
        h.projects.openExternal([alone])
        #expect(h.projects.workspace === inner)
        #expect(second.tabs.isEmpty)
        // A tab the project in front has for it already is good enough
        h.projects.openExternal([h.dir.url])
        h.workspace.open(h.dir.path("inner/deep.txt"))
        h.projects.openExternal([h.dir.path("inner/deep.txt")])
        #expect(h.projects.workspace === h.workspace)
        #expect(h.projects.list.count == 3)
    }

    /// The settings have one place to say that previews may do less now. It must not be that of a project,
    /// which can be closed.
    @Test func thePreviewsAreToldOfTheirPermissionsWhateverWasClosed() throws {
        let h = try WorkspaceHarness()
        let other = try TempDir()
        // Nothing here holds on to the closed one: it must be gone for this to mean something
        weak var gone: Workspace?
        do {
            gone = h.openProject(other.url)
            #expect(try h.projects.close(#require(gone)))
        }
        #expect(gone == nil)
        h.workspace.settings.previewScripts = .never
        #expect(h.viewers.permissionChanges == 1)
    }
}

/// The views of the window (which is never on screen) with the real editor
@MainActor
@Suite struct ProjectsWindowTests {
    @MainActor private struct Shown {
        let app: AppContext
        let context: WindowContext
        let host: NSHostingView<MainWindow>
        let window: NSWindow
        var text: CodeTextView { context.editor.textView }
        var workspace: Workspace { context.workspace }

        init(_ arguments: [URL], _ scratch: ScratchDefaults, in kind: NSWindow.Type = NSWindow.self) {
            app = AppContext(arguments: arguments.map(\.path), defaults: scratch.defaults,
                             settingsFile: nil, iconStore: nil, iconCache: nil)
            context = app.first
            host = NSHostingView(rootView: MainWindow(context: context))
            window = kind.init(contentRect: CGRect(x: 0, y: 0, width: 900, height: 500), styleMask: [.titled, .closable],
                               backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
        }

        /// Waits until the views have come round to what the models say
        func until(_ condition: () -> Bool) async throws {
            try await settle {
                host.layoutSubtreeIfNeeded()
                return condition()
            }
        }

        /// The editor is in the window with this text, and has the keyboard
        func types(into content: String) async throws {
            try await until { text.window === window && text.string == content && window.firstResponder === text }
        }

        /// A key that is pressed before the views had a turn: a character, and a command of the editor
        func press() {
            if let view = window.firstResponder as? NSTextView {
                view.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
            }
            _ = ShortcutDispatcher(projects: context.projects)
                .dispatch(context.workspace.keyBindings.binding(for: .duplicateLine)!, isComposing: false)
        }
    }

    /// The views come round to another text a moment after it was asked for. Until then the text view must not hold
    /// the one from before: the next key would change it, unseen.
    @Test func aKeyRightAfterGoingToAnotherProjectIsForThatProject() async throws {
        let dir = try TempDir(), other = try TempDir(), empty = try TempDir(), scratch = try ScratchDefaults()
        let shown = Shown([dir.url, try dir.file("a.txt", "alpha\n")], scratch)
        let first = shown.context.projects.front, a = try #require(shown.workspace.activeTab?.document)
        try await shown.types(into: "alpha\n")
        shown.context.projects.open(other.url)
        let second = shown.context.projects.front
        shown.workspace.open(try other.file("b.txt", "bravo\n"))
        let b = try #require(shown.workspace.activeTab?.document)
        try await shown.types(into: "bravo\n")

        shown.context.projects.show(first)
        shown.press()
        #expect(b.storage.string == "bravo\n" && !b.undoManager.canUndo)
        #expect(a.storage.string == "xalpha\nxalpha\n")
        try await shown.types(into: "xalpha\nxalpha\n")

        // To a project without a file: there is nothing to type into
        shown.context.projects.open(empty.url)
        let changed = a.editVersion
        shown.press()
        #expect(a.editVersion == changed)
        // Back before the views took the editor away: the keyboard is not lost
        shown.context.projects.show(second)
        shown.press()
        #expect(a.editVersion == changed)
        #expect(b.storage.string == "xbravo\nxbravo\n")
        shown.context.projects.show(shown.context.projects.list[2])
        try await shown.until { shown.text.window == nil }

        // Closing the project leads to one of the others
        shown.context.projects.show(second)
        try await shown.types(into: "xbravo\nxbravo\n")
        b.undoManager.removeAllActions()
        #expect(second.workspace?.save(try #require(second.workspace?.activeTab)) == true)
        let saved = b.storage.string
        #expect(shown.context.projects.close(shown.context.projects.list[2]))
        #expect(shown.context.projects.close(second))
        #expect(shown.workspace === first.workspace)
        shown.press()
        #expect(b.storage.string == saved)
        #expect(a.editVersion > changed)
    }

    /// The same within a project: another tab, the diff, a preview in place of the editor
    @Test func aKeyRightAfterGoingToAnotherTabIsForThatTab() async throws {
        let dir = try TempDir(), scratch = try ScratchDefaults()
        let shown = Shown([dir.url, try dir.file("a.txt", "alpha\n"), try dir.file("b.md", "bravo\n")], scratch)
        let workspace = shown.workspace, tabs = workspace.tabs
        let b = try #require(tabs[1].document)
        try await shown.types(into: "bravo\n")
        workspace.activate(tabs[0])
        let a = try #require(tabs[0].document)
        shown.press()
        #expect(b.storage.string == "bravo\n")
        #expect(a.storage.string == "xalpha\nxalpha\n")

        workspace.activate(tabs[1])
        workspace.setMode(.preview, of: tabs[1])
        // Nor when what was in front gives the keyboard back to the editor
        workspace.paletteDismissed()
        shown.press()
        #expect(b.storage.string == "bravo\n")
        workspace.setMode(.editor, of: tabs[1])
        shown.press()
        #expect(b.storage.string == "xbravo\nxbravo\n")

        workspace.diff.show(DiffModel.Target(file: ChangedFile(path: "b.md", status: .modified), source: .workTree, top: dir.url))
        workspace.activateDiff()
        let changed = b.editVersion
        shown.press()
        #expect(b.editVersion == changed)
        try await shown.until { shown.text.window == nil }
        workspace.closeDiff()
        try await shown.types(into: "xbravo\nxbravo\n")
    }

    /// A press of the mouse does here what the button does when it is let go: AppKit waits for that in a loop of its
    /// own, for which there is no mouse
    private final class PressedWindow: NSWindow {
        override func sendEvent(_ event: NSEvent) {
            guard event.type == .leftMouseDown, let button = standardWindowButton(.closeButton) else { return }
            if button.bounds.contains(button.convert(event.locationInWindow, from: nil)) { button.performClick(nil) }
        }
    }

    /// A click outside of the field uses the name that is being typed. Not one on the window's close button: that
    /// asks about all unsaved edits first, and a rename asks and saves on its own.
    /// The field loses the keyboard when the other project is shown for its question. With `comesBack`, the first is
    /// in front again when the user gives up (a question about its file), and what the field had to say comes late.
    @Test(arguments: [false, true])
    func theCloseButtonOfTheWindowDoesNotUseTheName(comesBack: Bool) async throws {
        let dir = try TempDir(), other = try TempDir(), scratch = try ScratchDefaults()
        let shown = Shown([dir.url, try dir.file("a.txt", "a\n")], scratch, in: PressedWindow.self)
        let projects = shown.context.projects, first = projects.front, window = shown.window
        let prompts = ScriptedPrompts()
        shown.app.windows.prompts = prompts
        var quits: [Bool] = []
        let closing = WindowCloseGuard { DispatchQueue.main.async { quits.append(projects.prepareToQuit()) } }

        projects.open(other.url)
        let b = shown.workspace.open(try other.file("b.txt", "b\n"))
        b.document?.storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "y")
        projects.show(first)
        let workspace = shown.workspace, a = try #require(workspace.activeTab)
        try await shown.types(into: "a\n")
        shown.press()
        let edited = try #require(a.document?.storage.string)
        let edit = workspace.treeEdit
        func click(_ point: CGPoint) throws {
            NSApplication.shared.sendEvent(try #require(NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
        }
        func name(_ text: String) async throws {
            edit.begin(.rename, at: dir.path("a.txt"), drawnFor: dir.url)
            try await shown.until { (window.firstResponder as? NSText)?.delegate is FocusableTextField.Field }
            edit.text = text
        }

        try await name("renamed.txt")
        prompts.saveAnswers = comesBack ? [.save, .save] : [.save, .cancel]
        if comesBack { try dir.file("a.txt", "changed outside\n") }
        // In place of the app's own, which the views have put there by now: that one would end the tests
        closing.attach(to: window)
        try #require(window.delegate === closing)
        let button = try #require(window.standardWindowButton(.closeButton))
        try click(button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil))
        try await settle { !quits.isEmpty }
        for _ in 0..<5 { try await Task.sleep(for: .milliseconds(20)) } // what the field may still have to say
        #expect(quits == [false])
        #expect(prompts.askedToSave == ["a.txt", "b.txt"])
        #expect(prompts.askedToOverwrite == (comesBack ? ["a.txt"] : []))
        #expect((projects.front === first) == comesBack)
        #expect(try dir.entries() == ["a.txt"])
        #expect(try dir.read("a.txt") == (comesBack ? "changed outside\n" : "a\n"))
        #expect(a.isDirty && b.isDirty)
        #expect(edit.text == "renamed.txt")

        // A click anywhere else does use it
        if comesBack { return }
        projects.show(first)
        try await shown.until { (window.firstResponder as? NSText)?.delegate is FocusableTextField.Field }
        prompts.saveAnswers = [.save]
        try click(CGPoint(x: 600, y: 200))
        try await settle { edit.draft == nil }
        #expect(try dir.entries() == ["renamed.txt"])
        #expect(try dir.read("renamed.txt") == edited)
    }

    /// The row of tabs is made anew with the project, and begins at its left end
    @Test func theTabThatIsShownIsInSightWhenTheProjectComesBack() async throws {
        let dir = try TempDir(), other = try TempDir(), scratch = try ScratchDefaults()
        let files = try (0..<16).map { try dir.file("a-file-with-a-long-name-\($0).txt") }
        let shown = Shown([dir.url] + files, scratch)
        let first = shown.context.projects.front
        /// How far the row of the files is scrolled: it is the only one that is wider than its place
        func scrolled() -> CGFloat? {
            func rows(_ view: NSView) -> [NSScrollView] {
                ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(rows)
            }
            return rows(shown.host).first { row in
                row !== shown.text.enclosingScrollView && (row.documentView?.frame.width ?? 0) > row.frame.width + 500
            }?.contentView.bounds.minX
        }
        try await shown.until { (scrolled() ?? 0) > 500 }
        shown.context.projects.open(other.url)
        try await shown.until { scrolled() == nil }
        shown.context.projects.show(first)
        try await shown.until { scrolled() != nil }
        for _ in 0..<20 where scrolled() ?? 0 < 500 {
            shown.host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect((scrolled() ?? 0) > 500)
    }

    /// The window's two rows of tabs, by where they are, measured from the top of the window
    private enum Row {
        case projects, files

        var extent: Range<CGFloat> {
            let title = Theme.Metrics.titleBarHeight
            return self == .projects ? 0..<title : title..<(title + Theme.Metrics.barHeight)
        }
    }

    private func row(_ row: Row, in shown: Shown) -> NSScrollView? {
        func rows(_ view: NSView) -> [NSScrollView] {
            ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(rows)
        }
        return rows(shown.host).first {
            let place = $0.convert($0.bounds, to: shown.host)
            return row.extent.contains(shown.host.isFlipped ? place.midY : shown.host.bounds.height - place.midY)
        }
    }

    /// The tab that is shown stays in sight when its row gets narrower, though the tabs do not
    @Test func theTabThatIsShownStaysInSightWhenTheWindowGetsNarrower() async throws {
        let dir = try TempDir(), scratch = try ScratchDefaults()
        let files = try (0..<8).map { try dir.file("a-file-with-a-long-name-\($0).txt") }
        let folders = try (0..<4).map { _ in try TempDir() }
        let shown = Shown([dir.url] + files, scratch)
        let projects = shown.context.projects, first = projects.front
        for folder in folders { projects.open(folder.url) }
        shown.window.setContentSize(CGSize(width: 780, height: 500))
        /// How much of the row's end, where its last tab is, is out of sight
        func hidden(_ which: Row) -> CGFloat? {
            guard let row = row(which, in: shown), let all = row.documentView?.frame.width, all > row.frame.width else { return nil }
            return all - row.contentView.bounds.maxX
        }
        try await shown.until { (hidden(.projects) ?? 100) < 5 }
        shown.window.setContentSize(CGSize(width: 640, height: 500))
        try await shown.until { row(.projects, in: shown).map { $0.frame.width < 300 } == true }
        for _ in 0..<20 where hidden(.projects) ?? 100 >= 5 {
            shown.host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect((hidden(.projects) ?? 100) < 5)

        // The files, when the sidebar comes back and takes some of the room
        shown.window.setContentSize(CGSize(width: 900, height: 500))
        projects.show(first)
        shown.workspace.sidebarVisible = false
        try await shown.until { (hidden(.files) ?? 100) < 10 }
        let before = try #require(row(.files, in: shown)).frame.width
        shown.workspace.sidebarVisible = true
        // It slides in, and the row is as wide as it stays only at the end
        let room = Theme.Metrics.sidebarDefaultWidth + Theme.provisional.sidebarEdgeWidth
        try await shown.until { row(.files, in: shown)?.frame.width == before - room }
        for _ in 0..<20 where hidden(.files) ?? 100 >= 10 {
            shown.host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect((hidden(.files) ?? 100) < 10)
    }

    /// The sidebar slides out and in within a project. What another project has is there at once.
    @Test func theSidebarSlidesWithinAProjectOnly() async throws {
        let dir = try TempDir(), other = try TempDir(), scratch = try ScratchDefaults()
        let shown = Shown([dir.url, try dir.file("a.txt", "first\n")], scratch)
        let projects = shown.context.projects, first = projects.front, editor = shown.context.editor.container
        func tree() -> FileTreeView? {
            func find(_ view: NSView) -> FileTreeView? { view as? FileTreeView ?? view.subviews.lazy.compactMap(find).first }
            return find(shown.host)
        }
        try await shown.types(into: "first\n")
        try await shown.until { tree() != nil }
        let there = try #require(tree()), beside = editor.frame.width

        // It is not gone yet, and when it is called back it is the same one
        shown.workspace.perform(.toggleSidebar)
        shown.host.layoutSubtreeIfNeeded()
        #expect(tree() === there)
        shown.workspace.perform(.toggleSidebar)
        shown.host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(400)) // longer than it takes: nothing takes it away afterwards
        try await shown.until { editor.frame.width == beside }
        #expect(tree() === there)

        // Out of sight it is not kept, and the editor has all the room and still the keyboard
        shown.workspace.perform(.toggleSidebar)
        try await shown.until { tree() == nil && editor.frame.width > beside + 200 }
        #expect(shown.workspace.treeEdit.scroller == nil)
        #expect(shown.window.firstResponder === shown.text)
        let alone = editor.frame.width

        projects.open(other.url)
        shown.workspace.open(try other.file("b.txt", "second\n"))
        try await shown.types(into: "second\n")
        try await shown.until { editor.frame.width == beside }
        var widths: Set<CGFloat> = []
        projects.show(first)
        try await shown.until {
            widths.insert(editor.frame.width)
            return tree() == nil && editor.frame.width == alone
        }
        #expect(widths.isSubset(of: [beside, alone]))
    }

    @Test func theEditorGoesFromProjectToProjectWithoutLosingTheKeyboard() async throws {
        let dir = try TempDir(), other = try TempDir(), scratch = try ScratchDefaults()
        for i in 0..<60 { try dir.file("file\(i).txt") }
        let shown = Shown([dir.url, try dir.file("a.txt", "first\n")], scratch)
        let context = shown.context, host = shown.host, window = shown.window
        let first = context.projects.front
        func shows(_ text: String) async throws {
            try await shown.until { shown.text.window === window && shown.text.string == text }
        }
        try await shows("first\n")
        let text = context.editor.textView
        text.setSelectedRange(NSRange(location: 2, length: 0))
        try await settle { context.workspace.treeEdit.scroller != nil }
        context.workspace.treeEdit.scroller?.scroll(110)

        // A project with nothing to show: the editor is out of the window, and takes the keyboard when it is back
        context.projects.open(other.url)
        try await settle {
            host.layoutSubtreeIfNeeded()
            return text.window == nil
        }
        context.workspace.open(try other.file("b.txt", "second\n"))
        try await shows("second\n")
        try await settle { window.firstResponder === text }

        // Between two that show a file it does not leave the window
        let field = NSTextField(string: "")
        host.addSubview(field)
        window.makeFirstResponder(field) // the search field of the project that is left, say
        #expect(context.projects.show(first))
        #expect(window.firstResponder === text)
        try await shows("first\n")
        #expect(window.firstResponder === text)
        #expect(text.selectedRange().location == 2) // the cursor, as when a file's tab is shown again
        // The file tree is that of the project, where it was
        try await settle {
            host.layoutSubtreeIfNeeded()
            return context.workspace.treeEdit.scroller != nil
        }
        context.workspace.panel = .search
        try await settle {
            host.layoutSubtreeIfNeeded()
            return context.workspace.treeEdit.scroller == nil
        }
        #expect(context.workspace.treeScroll == 110)
    }
}

/// What goes away with a project, and what is asked before
@MainActor
@Suite struct ProjectsClosingTests {
    @Test func closingAsksAboutTheEditsAndCanBeCancelled() throws {
        let h = try WorkspaceHarness()
        let other = try TempDir()
        let tab = try h.open("a.txt", "a\n")
        try h.open("b.txt")
        h.type("x", in: tab)
        let second = h.openProject(other.url)

        // It is shown with the file the question is about, and stays when the answer is "cancel"
        h.prompts.whileAsking = { [projects = h.projects, first = h.workspace] asked in
            #expect(projects.workspace === first)
            #expect(first.activeTab === asked)
        }
        #expect(!h.projects.close(h.workspace))
        #expect(h.projects.list.count == 2)
        #expect(h.names == ["a.txt", "b.txt"])
        #expect(tab.isDirty)

        #expect(try h.projects.show(h.project(of: second)))
        h.prompts.saveAnswers = [.save]
        #expect(h.projects.close(h.workspace))
        #expect(try h.dir.read("a.txt") == "xa\n")
        // Back to the project the user was in
        #expect(h.projects.workspace === second)
        #expect(h.projects.list.count == 1)
        #expect(h.editor.letGo.sorted() == ["a.txt", "b.txt"])
        #expect(h.viewers.discarded.sorted() == ["a.txt", "b.txt"])
    }

    /// With nothing to ask, a project behind is closed without coming to the front
    @Test func closingAProjectBehindDoesNotShowIt() throws {
        let h = try WorkspaceHarness()
        let other = try TempDir()
        try h.open("a.txt")
        let second = h.openProject(other.url)
        let reads = h.repository.folders.count
        #expect(h.projects.close(h.workspace))
        #expect(h.projects.workspace === second)
        #expect(h.repository.folders.count == reads)
    }

    @Test func theNextOneTakesThePlaceAndABlankOneThatOfTheLast() throws {
        let h = try WorkspaceHarness()
        let folders = try [TempDir(), TempDir()]
        let all = [h.workspace] + folders.map { h.openProject($0.url) }
        #expect(try h.projects.show(h.project(of: all[1])))
        all[1].perform(.closeProject)
        #expect(h.projects.workspace === all[2])
        all[2].perform(.closeProject)
        #expect(h.projects.workspace === all[0])
        all[0].perform(.closeProject)
        #expect(h.projects.workspace.isBlank)
        #expect(h.projects.list.count == 1)
        #expect(!h.projects.workspace.isEnabled(.closeProject))
        h.relaunch()
        #expect(h.projects.workspace.isBlank)
        #expect(h.projects.list.count == 1)
    }

    /// Nothing holds on to a closed project: not the turns of the fetch, not a watcher, not a read that was
    /// under way
    @Test func aClosedProjectIsGone() async throws {
        let h = try WorkspaceHarness(watching: true)
        let other = try TempDir()
        weak var gone: Workspace?
        weak var document: Document?
        do {
            let second = h.openProject(other.url)
            gone = second
            document = second.open(try other.file("x.txt")).document
            #expect(h.projects.close(second))
        }
        try await drain { gone == nil && document == nil }
    }

    /// Every question about every project comes before anything is saved
    @Test func quittingAsksAboutAllBeforeItSavesAny() throws {
        let h = try WorkspaceHarness()
        let other = try TempDir()
        h.type("x", in: try h.open("a.txt", "a\n"))
        let second = h.openProject(other.url)
        h.type("y", in: second.open(try other.file("b.txt", "b\n")))

        h.prompts.saveAnswers = [.save, .cancel]
        #expect(!h.projects.prepareToQuit())
        #expect(h.prompts.askedToSave == ["b.txt", "a.txt"]) // the project in front first
        #expect(try h.dir.read("a.txt") == "a\n")
        #expect(try other.read("b.txt") == "b\n")
        #expect(h.workspace.tabs[0].isDirty && second.tabs[0].isDirty)

        #expect(try h.projects.show(h.project(of: second)))
        h.prompts.saveAnswers = [.save, .save]
        #expect(h.projects.prepareToQuit())
        #expect(try h.dir.read("a.txt") == "xa\n")
        #expect(try other.read("b.txt") == "yb\n")
        // The next launch comes back to where the user was, not to the project that was asked about last
        h.relaunch()
        #expect(h.projects.workspace.rootURL == other.url)
        #expect(h.projectNames.count == 2)
    }

    /// Showing another project for a question leaves the one in front, which uses a name that is being typed in its
    /// file tree. Not here: a rename asks and saves on its own, before the other questions were answered.
    @Test func aNameThatIsBeingTypedWaitsWhileQuittingAsks() throws {
        for renamed in ["lib/a.txt", "lib"] {
            let h = try WorkspaceHarness()
            let other = try TempDir()
            let second = h.openProject(other.url)
            let b = second.open(try other.file("b.txt", "b\n"))
            h.type("y", in: b)
            #expect(try h.projects.show(h.project(of: h.workspace)))
            let a = try h.open("lib/a.txt", "a\n")
            h.type("x", in: a)
            let edit = h.workspace.treeEdit
            edit.begin(.rename, at: h.dir.path(renamed), drawnFor: h.dir.url)
            edit.text = "new"
            let draft = edit.draft

            h.prompts.saveAnswers = [.save, .cancel]
            #expect(!h.projects.prepareToQuit())
            #expect(h.prompts.askedToSave == ["a.txt", "b.txt"])
            #expect(try h.dir.read("lib/a.txt") == "a\n")
            #expect(a.isDirty && b.isDirty)
            #expect(edit.draft == draft && edit.text == "new")
            // The field went away with its project, and says so late: the user has not left the name
            #expect(!h.workspace.isInFront)
            edit.commit(of: draft, returningKeyboard: false)
            #expect(edit.draft == draft)
            #expect(h.prompts.askedToSave.count == 2)

            // Quitting after all: every file is asked about once and saved, and the name is given up
            h.prompts.saveAnswers = [.save, .save]
            #expect(h.projects.prepareToQuit())
            #expect(h.prompts.askedToSave.count == 4)
            #expect(try h.dir.read("lib/a.txt") == "xa\n")
            #expect(try other.read("b.txt") == "yb\n")
            // Not quitting, the name is used when the project is left as usual
            #expect(try h.projects.show(h.project(of: h.workspace)))
            #expect(try h.projects.show(h.project(of: second)))
            #expect(try h.dir.entries() == (renamed == "lib" ? ["new"] : ["lib"]))
            #expect(a.isDirty == false && edit.draft == nil)
        }
    }

    /// Finder can hand a file over while the question about another one is up. It was not asked about, and is not
    /// closed unseen with the project.
    @Test func aFileThatIsOpenedBehindTheQuestionKeepsTheProject() throws {
        let h = try WorkspaceHarness()
        let other = try TempDir()
        _ = h.openProject(other.url)
        #expect(try h.projects.show(h.project(of: h.workspace)))
        h.type("x", in: try h.open("a.txt", "a\n"))
        let late = try h.dir.file("new.pdf")
        h.prompts.saveAnswers = [.save]
        h.prompts.whileAsking = { [projects = h.projects] _ in projects.openExternal([late]) }
        #expect(!h.projects.close(h.workspace))
        #expect(try h.dir.read("a.txt") == "xa\n")
        #expect(h.names == ["new.pdf"])
        #expect(h.projects.list.count == 2)
        #expect(h.projects.close(h.workspace))
        #expect(h.viewers.discarded == ["a.txt", "new.pdf"])
    }

    /// The name is used as when anything else is clicked, once all files are closed. The new file gets no tab.
    @Test func aNameThatIsBeingTypedIsUsedWhenTheProjectIsClosed() throws {
        for isBehind in [false, true] {
            let h = try WorkspaceHarness()
            let other = try TempDir()
            _ = h.openProject(other.url)
            #expect(try h.projects.show(h.project(of: h.workspace)))
            h.type("x", in: try h.open("a.txt", "a\n"))
            h.workspace.treeEdit.begin(.newFile, at: h.dir.url, drawnFor: h.dir.url)
            h.workspace.treeEdit.text = "new.txt"
            if isBehind {
                // Left there by quitting that was given up
                h.projects.list[1].workspace?.open(try other.file("b.txt"))
                h.type("y", in: try #require(h.projects.list[1].workspace?.activeTab))
                h.prompts.saveAnswers = [.save, .cancel]
                #expect(!h.projects.prepareToQuit())
                #expect(!h.workspace.isInFront)
            }
            h.prompts.saveAnswers = [.save]
            #expect(h.projects.close(h.workspace))
            #expect(try h.dir.entries() == ["a.txt", "new.txt"])
            #expect(h.workspace.tabs.isEmpty)
            #expect(h.editor.letGo == ["a.txt"])
            #expect(h.projects.list.count == 1)
        }
    }

    /// Closing is what uses the name then, not the field: also when the project is not in front by that time
    @Test func aNameIsUsedThoughTheProjectIsClosedBehind() throws {
        for wentBehindWhileClosing in [true, false] {
            let h = try WorkspaceHarness()
            let other = try TempDir()
            let second = h.openProject(other.url)
            let b = second.open(try other.file("b.txt", "b\n"))
            #expect(try h.projects.show(h.project(of: h.workspace)))
            let edit = h.workspace.treeEdit
            if wentBehindWhileClosing { h.type("x", in: try h.open("a.txt", "a\n")) }
            edit.begin(.newFile, at: h.dir.url, drawnFor: h.dir.url)
            edit.text = "new.txt"
            if wentBehindWhileClosing {
                h.prompts.saveAnswers = [.save]
                h.prompts.whileAsking = { [projects = h.projects] _ in projects.openExternal([other.url]) }
            } else {
                h.type("y", in: b)
                #expect(!h.projects.prepareToQuit())
                #expect(edit.text == "new.txt")
            }
            #expect(!h.workspace.isInFront == !wentBehindWhileClosing)
            #expect(h.projects.close(h.workspace))
            #expect(try h.dir.entries() == (wentBehindWhileClosing ? ["a.txt", "new.txt"] : ["new.txt"]))
            #expect(h.workspace.tabs.isEmpty)
            #expect(h.projects.workspace === second)
        }
    }

    /// Finder asks for the folder of the project that is being closed: it stays, without the files that are closed
    @Test func aFolderThatIsAskedForBehindTheQuestionKeepsItsProject() throws {
        let h = try WorkspaceHarness(), other = try TempDir()
        #expect(h.projects.open(other.url))
        #expect(try h.projects.show(h.project(of: h.workspace)))
        h.type("x", in: try h.open("a.txt"))
        h.prompts.saveAnswers = [.discard]
        h.prompts.whileAsking = { [projects = h.projects, url = h.dir.url] _ in projects.openExternal([url]) }
        #expect(!h.projects.close(h.workspace))
        #expect(h.projects.list.count == 2 && h.projects.workspace === h.workspace && h.workspace.rootURL == h.dir.url)
        h.prompts.whileAsking = nil
        #expect(h.projects.close(h.workspace))
        #expect(h.projects.list.count == 1)
    }

    /// So does a file of it that has a tab, and that tab is the one that stays
    @Test(arguments: [false, true])
    func aFileThatIsAskedForBehindTheQuestionKeepsItsTab(hasFolder: Bool) throws {
        let h = try WorkspaceHarness(folder: hasFolder), other = try TempDir()
        h.type("x", in: try h.open("a.txt"))
        let wanted = try h.open("b.txt")
        #expect(h.projects.open(other.url))
        h.prompts.saveAnswers = [.discard]
        h.prompts.whileAsking = { [projects = h.projects, url = wanted.url] _ in projects.openExternal([url]) }
        #expect(!h.projects.close(h.workspace))
        #expect(h.projects.tabs.count == 2 && h.projects.workspace === h.workspace)
        #expect(h.names == ["b.txt"] && h.workspace.activeTab === wanted)
        h.prompts.whileAsking = nil
        #expect(h.projects.close(h.workspace))
        #expect(h.projects.tabs.count == 1)
    }

    /// The project that is closed is behind. The one in front is left to ask about it, and a name that was being typed
    /// there is wrong: what Finder asks for behind that report stays, whether it has a tab or gets one.
    @Test(arguments: [false, true])
    func aFileThatIsAskedForWhileAnotherProjectIsLeftKeepsItsTab(isNew: Bool) throws {
        let h = try WorkspaceHarness(), other = try TempDir(), closed = h.workspace
        h.type("x", in: try h.open("a.txt"))
        let tab = try h.open("b.txt"), wanted = isNew ? try h.dir.file("c.txt") : tab.url
        #expect(h.projects.open(other.url))
        try other.file("taken.txt")
        let edit = h.projects.workspace.treeEdit
        edit.begin(.newFile, at: other.url, drawnFor: other.url)
        edit.text = "taken.txt"
        h.prompts.whileReporting = { [projects = h.projects] in projects.openExternal([wanted]) }
        h.prompts.saveAnswers = [.discard]
        #expect(!h.projects.close(closed))
        #expect(h.prompts.problems == [.nameTaken("taken.txt")] && h.prompts.askedToSave == ["a.txt"])
        #expect(h.projects.list.count == 2 && closed.tabs.map(\.name) == [wanted.lastPathComponent])
    }

    /// A rename asks and saves on its own. It has to wait until the questions about closing were answered, and is
    /// not made when the project stays.
    @Test func aRenameThatIsBeingTypedWaitsWhileClosingAsks() throws {
        for closesTabsOnly in [false, true] {
            let h = try WorkspaceHarness()
            let other = try TempDir()
            let second = h.openProject(other.url)
            #expect(try h.projects.show(h.project(of: h.workspace)))
            let a = try h.open("a.txt", "a\n"), b = try h.open("b.txt", "b\n")
            h.type("x", in: a)
            h.type("y", in: b)
            let edit = h.workspace.treeEdit
            edit.begin(.rename, at: h.dir.path("a.txt"), drawnFor: h.dir.url)
            edit.text = "new.txt"
            let close = { closesTabsOnly ? h.workspace.closeAll() : h.projects.close(h.workspace) }

            h.prompts.saveAnswers = [.save, .cancel]
            // Going to another project behind the question does not use it either
            h.prompts.whileAsking = { [projects = h.projects] tab in
                if tab === b { projects.openExternal([other.url]) }
            }
            #expect(!close())
            #expect(h.projects.workspace === second)
            #expect(h.prompts.askedToSave.count == 2)
            #expect(try h.dir.read("a.txt") == "a\n")
            #expect(a.isDirty && b.isDirty)
            #expect(edit.draft != nil && edit.text == "new.txt")

            h.prompts.whileAsking = nil
            #expect(try h.projects.show(h.project(of: h.workspace)))
            h.prompts.saveAnswers = [.save, .save]
            #expect(close())
            #expect(h.prompts.askedToSave.count == 4)
            // With the project the name goes too, and is used; with the files alone the field is still there
            #expect(try h.dir.entries() == [closesTabsOnly ? "a.txt" : "b.txt", closesTabsOnly ? "b.txt" : "new.txt"])
            #expect((edit.draft == nil) == !closesTabsOnly)
        }
    }

    /// The same as above, with the file that is handed over while the name is being typed
    @Test func aFileThatIsOpenedWhileANameIsTypedKeepsTheProject() throws {
        let h = try WorkspaceHarness()
        let other = try TempDir()
        _ = h.openProject(other.url)
        #expect(try h.projects.show(h.project(of: h.workspace)))
        h.type("x", in: try h.open("a.txt", "a\n"))
        h.workspace.treeEdit.begin(.rename, at: h.dir.path("a.txt"), drawnFor: h.dir.url)
        h.workspace.treeEdit.text = "b.txt"
        let late = try h.dir.file("new.pdf")
        h.prompts.saveAnswers = [.save]
        h.prompts.whileAsking = { [projects = h.projects] _ in projects.openExternal([late]) }
        #expect(!h.projects.close(h.workspace))
        #expect(h.names == ["new.pdf"])
        #expect(h.projects.list.count == 2)
    }

    /// The same file in two projects, one folder inside the other: whichever is saved later finds a file that is
    /// not the one it was opened from, and asks
    @Test func aFileThatIsOpenInTwoProjectsIsNotWrittenOverUnasked() throws {
        let h = try WorkspaceHarness()
        let file = try h.dir.file("inner/a.txt", "base\n")
        let outer = h.workspace.open(file)
        let inner = h.openProject(h.dir.path("inner"))
        let tab = inner.open(file)
        #expect(tab !== outer)
        h.type("outer ", in: outer)
        h.type("inner ", in: tab)
        #expect(inner.save(tab))
        #expect(!h.workspace.save(outer))
        #expect(h.prompts.askedToOverwrite == ["a.txt"])
        #expect(h.projects.workspace === h.workspace) // the question is about what is on screen
        #expect(try h.dir.read("inner/a.txt") == "inner base\n")
        #expect(outer.isDirty)
    }
}

/// What a project does while another one is in front: nothing, unless the user wants it kept up to date
@MainActor
@Suite struct ProjectsBehindTests {
    @Test func aProjectBehindRestsAndCatchesUp() async throws {
        let h = try WorkspaceHarness(folder: false)
        h.repository.gitDirectory = h.dir.path(".git").path
        h.workspace.openFolder(h.dir.url)
        let front = try h.open("a.txt", "one\n"), behind = try h.open("b.txt", "one\n")
        h.workspace.activate(front)
        await drain()
        let other = try TempDir()
        _ = h.openProject(other.url)
        await drain()
        let reads = h.repository.folders.filter { $0 == h.dir.url.path }.count
        h.index.asked = []

        try h.dir.file("a.txt", "changed\n")
        try h.dir.file("b.txt", "changed\n")
        try h.dir.file("new.txt")
        h.projects.appBecameActive()
        await drain()
        #expect(front.document?.storage.string == "one\n")
        #expect(h.repository.folders.filter { $0 == h.dir.url.path }.count == reads)
        #expect(h.index.asked.isEmpty)

        #expect(try h.projects.show(h.project(of: h.workspace)))
        // The texts are as the disk has them at once, and git is asked once
        #expect(front.document?.storage.string == "changed\n")
        #expect(behind.document?.storage.string == "changed\n")
        #expect(h.workspace.fileTree?.children?.map(\.url.lastPathComponent) == ["a.txt", "b.txt", "new.txt"])
        await drain()
        #expect(h.repository.folders.filter { $0 == h.dir.url.path }.count == reads + 1)
        // For the markers, only the file in front
        #expect(h.index.asked == ["a.txt"])
    }

    /// With the real watchers. What the other project hears of shows that time has passed.
    @Test func aProjectBehindIsNotWatched() async throws {
        let h = try WorkspaceHarness(watching: true)
        let other = try TempDir(), elsewhere = try TempDir()
        let inside = try h.open("a.txt", "one\n")
        let outside = h.workspace.open(try elsewhere.file("alone.txt", "one\n"))
        await drain()
        let second = h.openProject(other.url)
        let seen = second.open(try other.file("b.txt", "one\n"))
        await drain()
        try h.dir.file("a.txt", "two\n")
        try elsewhere.file("alone.txt", "two\n")
        for turn in 1...3 {
            try other.file("b.txt", "turn \(turn)\n")
            try await settle { seen.document?.storage.string == "turn \(turn)\n" }
        }
        #expect(inside.document?.storage.string == "one\n")
        #expect(outside.document?.storage.string == "one\n")
        #expect(try h.projects.show(h.project(of: h.workspace)))
        #expect(inside.document?.storage.string == "two\n")
        #expect(outside.document?.storage.string == "two\n")
        // And it is watched again
        try h.dir.file("a.txt", "three\n")
        try await settle { inside.document?.storage.string == "three\n" }
        try elsewhere.file("alone.txt", "three\n")
        try await settle { outside.document?.storage.string == "three\n" }
    }

    /// A read of the repository can end after the project was left. What it found out is taken in, and starts no
    /// watcher.
    @Test func aReadThatEndsBehindStartsNothing() async throws {
        let h = try WorkspaceHarness(watching: true)
        let gate = Gate<GitGraphModel.Snapshot>()
        h.workspace.git.load = { _, _ in await gate.wait() }
        h.workspace.git.refresh()
        try await drain { gate.arrivals == 1 }
        let tab = try h.open("a.txt", "one\n")
        let other = try TempDir()
        let second = h.openProject(other.url)
        let seen = second.open(try other.file("b.txt", "one\n"))
        h.repository.gitDirectory = h.dir.path(".git").path
        gate.release(0, h.repository.read(h.dir.url))
        try await drain { h.workspace.git.topLevel != nil }
        try h.dir.file("a.txt", "two\n")
        for turn in 1...3 {
            try other.file("b.txt", "turn \(turn)\n")
            try await settle { seen.document?.storage.string == "turn \(turn)\n" }
        }
        #expect(tab.document?.storage.string == "one\n")
    }

    /// An event of a file is acted on a moment after it came. By then the project may be behind.
    @Test func anEventThatIsStillWaitingIsLeftForLater() async throws {
        let h = try WorkspaceHarness(watching: true)
        let elsewhere = try TempDir(), other = try TempDir()
        let gate = Gate<Void>()
        h.sleeps.gate = gate
        let tab = h.workspace.open(try elsewhere.file("alone.txt", "one\n"))
        try await drain { gate.arrivals >= 1 }
        _ = h.openProject(other.url)
        try elsewhere.file("alone.txt", "two\n")
        h.sleeps.gate = nil
        for i in 0..<gate.arrivals { gate.release(i) }
        await drain()
        #expect(tab.document?.storage.string == "one\n")
        #expect(try h.projects.show(h.project(of: h.workspace)))
        #expect(tab.document?.storage.string == "two\n")
    }

    /// git is asked a moment after a file has changed. A project that was left by then does not ask any more, and
    /// everything is read when it is shown again.
    @Test func gitIsNotAskedForAProjectThatWasLeftMeanwhile() async throws {
        let h = try WorkspaceHarness(folder: false)
        h.repository.gitDirectory = h.dir.path(".git").path
        try h.dir.file("a.txt") // there before the tree is read: a new file has the whole repository read
        h.workspace.openFolder(h.dir.url)
        try h.open("a.txt")
        try await drain { h.workspace.git.isRepository }
        await drain()
        let other = try TempDir()
        let gate = Gate<Void>()
        h.sleeps.gate = gate
        let reads = h.changes.reads
        h.index.asked = []
        h.workspace.fileEvents([FileWatcher.Event(path: h.dir.path("a.txt").path)])
        try await drain { gate.arrivals == 1 }
        gate.release(0)
        try await drain { gate.arrivals == 2 } // the wait before the list of changed files is read
        h.workspace.activeTab?.document?.indexChanged(inFront: true, delay: .milliseconds(100))
        _ = h.openProject(other.url)
        h.sleeps.gate = nil
        gate.release(1)
        await drain()
        #expect(h.changes.reads == reads)
        #expect(h.index.asked.isEmpty)
        // Asked for again, it is read
        #expect(try h.projects.show(h.project(of: h.workspace)))
        await drain()
        #expect(h.index.asked == ["a.txt"])
        h.workspace.git.refreshChanges()
        try await drain { h.changes.reads == reads + 1 }
    }

    /// The setting: projects behind follow the disk and git, though not the graph, which nobody sees
    @Test func theUserCanHaveThemKeptUpToDate() async throws {
        let h = try WorkspaceHarness(folder: false)
        h.repository.gitDirectory = h.dir.path(".git").path
        h.workspace.openFolder(h.dir.url)
        h.workspace.panel = .graph
        let tab = try h.open("a.txt", "one\n")
        let other = try TempDir()
        _ = h.openProject(other.url)
        await drain()
        try h.dir.file("a.txt", "two\n")
        // Turned on, they catch up at once
        h.workspace.settings.backgroundProjects = true
        #expect(tab.document?.storage.string == "two\n")
        await drain()
        let reads = h.repository.folders.count, lists = h.changes.reads
        let graphs = zip(h.repository.folders, h.repository.graphsAsked).filter { $0.0 == h.dir.url.path }.map(\.1)
        #expect(graphs.last == false)

        h.changes.answer = [ChangedFile(path: "a.txt", status: .modified)]
        try h.dir.file("a.txt", "three\n")
        h.workspace.fileEvents([FileWatcher.Event(path: h.dir.path("a.txt").path)])
        try await drain { tab.document?.storage.string == "three\n" && h.workspace.git.changes.count == 1 }
        #expect(h.changes.reads == lists + 1) // the count on its tab
        #expect(h.repository.folders.count == reads)
        // Coming back, the graph is read, which was not
        #expect(try h.projects.show(h.project(of: h.workspace)))
        await drain()
        #expect(h.repository.graphsAsked.last == true)
        // Turned off, those behind rest
        h.workspace.settings.backgroundProjects = false
        let second = h.projects.list[1]
        #expect(h.projects.show(second))
        try h.dir.file("a.txt", "four\n")
        h.projects.appBecameActive()
        #expect(tab.document?.storage.string == "three\n")
    }

    /// The list of changes is about the whole repository, and what is watched is the folder: what another project of the
    /// same repository changed is seen when the list is shown again
    @Test func theListOfChangesIsReadAgainWhenItsProjectComesBack() async throws {
        let h = try WorkspaceHarness(folder: false)
        h.repository.gitDirectory = h.dir.path(".git").path
        h.workspace.settings.backgroundProjects = true
        h.workspace.openFolder(h.dir.url)
        h.workspace.panel = .git
        let other = try TempDir()
        _ = h.openProject(other.url)
        await drain()
        let reads = h.repository.folders.count { $0 == h.dir.url.path }
        #expect(try h.projects.show(h.project(of: h.workspace)))
        await drain()
        #expect(h.repository.folders.count { $0 == h.dir.url.path } == reads + 1)
        #expect(h.repository.graphsAsked.last == false)
    }

    /// The turns of the fetch go on behind, so that whoever goes back and forth gets one some time
    @Test func nothingIsFetchedForAProjectBehind() async throws {
        let h = try WorkspaceHarness(folder: false)
        h.git.holdsTurns = true
        h.repository.gitDirectory = h.dir.path(".git").path
        h.workspace.settings.autoFetch = true
        h.workspace.openFolder(h.dir.url)
        try await drain { h.git.turns.arrivals == 1 && h.workspace.git.isRepository }
        let other = try TempDir()
        h.repository.gitDirectory = nil // the second is no repository
        _ = h.openProject(other.url)
        try await drain { h.git.turns.arrivals == 2 }
        h.git.turns.release(0)
        try await drain { h.git.turns.arrivals == 3 }
        #expect(h.git.fetches == 0)
        h.repository.gitDirectory = h.dir.path(".git").path
        #expect(try h.projects.show(h.project(of: h.workspace)))
        await drain()
        h.git.turns.release(2)
        try await drain { h.git.fetches == 1 }
    }
}

/// The next launch
@MainActor
@Suite struct ProjectsSessionTests {
    @Test func allProjectsComeBackAndOnlyTheOneInFrontIsRead() async throws {
        let h = try WorkspaceHarness()
        let other = try TempDir()
        try h.open("a.txt", "one\ntwo\n").document?.savedSelection = NSRange(location: 5, length: 0)
        h.workspace.panel = .search
        let second = h.openProject(other.url)
        second.open(try other.file("b.txt"))
        let names = h.projectNames
        await drain()
        let reads = h.repository.folders.count

        // Over two launches in which nobody went to the first
        h.relaunch()
        h.relaunch()
        await drain()
        #expect(h.projectNames == names)
        #expect(h.projects.workspace.rootURL == other.url)
        #expect(h.names == ["b.txt"])
        #expect(h.projects.list[0].workspace == nil)
        #expect(Set(h.repository.folders.dropFirst(reads)) == [other.url.path])

        #expect(h.projects.show(h.projects.list[0]))
        let first = h.projects.workspace
        #expect(first.rootURL == h.dir.url)
        #expect(first.panel == .search)
        #expect(first.activeTab?.name == "a.txt")
        #expect(first.activeTab?.document?.savedSelection.location == 5)
    }

    /// A folder can be away (moved, on a disk that is not there). Its place in the row is not lost for that.
    @Test func aFolderThatCannotBeReadKeepsItsTab() throws {
        let h = try WorkspaceHarness(folder: false)
        for name in ["one", "two", "three"] { _ = h.openProject(try h.dir.folder(name)) }
        let away = try TempDir()
        try FileManager.default.moveItem(at: h.dir.path("three"), to: away.path("three"))
        h.relaunch()
        // It was in front. Nothing takes its place, and nothing is said at launch.
        #expect(h.projects.workspace.isBlank)
        #expect(h.projects.list.prefix(3).map(h.projects.name) == ["one", "two", "three"])
        #expect(h.prompts.problems.isEmpty)
        #expect(!h.projects.show(h.projects.list[2]))
        #expect(h.prompts.problems == [.projectUnreadable(name: "three")])
        #expect(h.projects.workspace.isBlank)

        #expect(h.projects.show(h.projects.list[1]))
        #expect(h.projectNames == ["one", "two", "three"]) // the blank one is gone
        h.projects.showNeighbor(by: 1) // passes it over, without a word
        #expect(h.projects.workspace.rootURL?.lastPathComponent == "one")
        #expect(h.prompts.problems.count == 1)
        h.relaunch()
        #expect(h.projectNames == ["one", "two", "three"])
        try FileManager.default.moveItem(at: away.path("three"), to: h.dir.path("three"))
        #expect(h.projects.show(h.projects.list[2]))
        // The tab of one that cannot be read can be closed
        try FileManager.default.moveItem(at: h.dir.path("two"), to: away.path("two"))
        h.relaunch()
        #expect(h.projects.close(h.projects.list[1]))
        #expect(h.projectNames == ["one", "three"])
    }

    /// A folder that goes away on the way there (the name that was being typed was its new one), or in whose place
    /// there is a file by now: the files that were open in it are still known on the next launch
    @Test func whatWasOpenIsNotForgottenWhenTheFolderIsGone() throws {
        for renamedOnTheWay in [true, false] {
            let h = try WorkspaceHarness()
            let inner = h.openProject(try h.dir.folder("inner"))
            inner.open(try h.dir.file("inner/a.txt"))
            #expect(try h.projects.show(h.project(of: h.workspace)))
            h.relaunch()
            let first = h.workspace, folder = h.dir.path("inner"), away = h.dir.path("moved")
            if renamedOnTheWay {
                first.treeEdit.begin(.rename, at: folder, drawnFor: h.dir.url)
                first.treeEdit.text = "moved"
            } else {
                try FileManager.default.moveItem(at: folder, to: away)
                try h.dir.file("inner")
            }
            #expect(!h.projects.show(h.projects.list[1]))
            #expect(h.prompts.problems == [.projectUnreadable(name: "inner")])
            #expect(h.projects.workspace === first && first.isInFront)
            #expect(h.projects.list[1].workspace == nil)
            h.relaunch()
            #expect(h.projects.workspace.rootURL == h.dir.url)
            if !renamedOnTheWay { try FileManager.default.removeItem(at: folder) }
            try FileManager.default.moveItem(at: away, to: folder)
            #expect(h.projects.show(h.projects.list[1]))
            #expect(h.projects.workspace.tabs.map(\.name) == ["a.txt"])
        }
    }

    /// A folder that can be listed, while what is in it cannot be reached, is not one without files
    @Test func whatWasOpenIsNotForgottenWhenTheFolderCannotBeEntered() throws {
        let h = try WorkspaceHarness(folder: false)
        h.openProject(try h.dir.folder("one")).open(try h.dir.file("one/a.txt"))
        func allow(_ mode: Int) throws {
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: h.dir.path("one").path)
        }
        try allow(0o400)
        defer { try? allow(0o700) }
        h.relaunch()
        #expect(h.workspace.isBlank)
        #expect(!h.projects.show(h.projects.list[0]))
        #expect(h.prompts.problems == [.projectUnreadable(name: "one")])
        try allow(0o700)
        h.relaunch()
        #expect(h.projects.show(h.projects.list[0]))
        #expect(h.projects.workspace.tabs.map(\.name) == ["a.txt"])
    }

    /// The file was moved and a link left in its place. It is the same file by whatever path it is handed over: the
    /// one that was recorded, one through another link, or that of its new place.
    @Test(arguments: ["real/file.txt", "alias/file.txt", "real/moved.txt"], [true, false])
    func aRecordedFileThatBecameALinkIsFound(by path: String, withFolder: Bool) throws {
        let h = try WorkspaceHarness(folder: withFolder)
        let other = try TempDir(), elsewhere = try TempDir()
        let alone = try elsewhere.file("real/file.txt")
        try elsewhere.link("alias", to: "real")
        h.workspace.open(elsewhere.path("alias/file.txt"))
        _ = h.openProject(other.url)
        try FileManager.default.moveItem(at: alone, to: elsewhere.path("real/moved.txt"))
        try elsewhere.link("real/file.txt", to: "moved.txt")
        h.relaunch()
        #expect(h.projects.list[0].workspace == nil)
        h.projects.openExternal([elsewhere.path(path)])
        #expect(h.projects.front === h.projects.list[0])
        #expect(h.projects.workspace.tabs.map(\.name) == ["moved.txt"])
        #expect(h.projects.list[1].workspace?.tabs.isEmpty == true)
    }

    /// The same for one in the folder of the project that leads out of it by now
    @Test func aRecordedFileThatLeadsOutOfItsFolderIsFound() throws {
        let h = try WorkspaceHarness()
        let other = try TempDir(), elsewhere = try TempDir()
        let file = try h.open("a.txt").url
        _ = h.openProject(other.url)
        try FileManager.default.moveItem(at: file, to: elsewhere.path("a.txt"))
        try h.dir.link("a.txt", to: elsewhere.path("a.txt").path)
        h.relaunch()
        h.projects.openExternal([file])
        #expect(h.projects.workspace.rootURL == h.dir.url)
        #expect(h.projects.workspace.tabs.map(\.url) == [elsewhere.path("a.txt")])
        #expect(h.projects.list[1].workspace?.tabs.isEmpty == true)
    }

    /// The folder was moved and a link left in its place: the paths still lead to the files
    @Test func whatWasOpenComesBackThroughALink() throws {
        let h = try WorkspaceHarness(folder: false)
        h.openProject(try h.dir.folder("one")).open(try h.dir.file("one/a.txt"))
        try FileManager.default.moveItem(at: h.dir.path("one"), to: h.dir.path("two"))
        try h.dir.link("one", to: "two")
        h.relaunch()
        #expect(h.workspace.rootURL == h.dir.path("two"))
        #expect(h.workspace.tabs.map(\.url) == [h.dir.path("two/a.txt")])
    }

    /// Finder hands over a file that is open in a project nobody has gone to since the launch
    @Test func aFileIsFoundInAProjectThatWasNotShownYet() throws {
        let h = try WorkspaceHarness()
        let other = try TempDir(), elsewhere = try TempDir()
        let alone = try elsewhere.file("alone.txt")
        h.workspace.open(alone)
        _ = h.openProject(other.url)
        h.relaunch()
        #expect(h.projects.list[0].workspace == nil)
        h.projects.openExternal([alone])
        #expect(h.projects.workspace.rootURL == h.dir.url)
        #expect(h.projects.workspace.tabs.map(\.name) == ["alone.txt"])
        #expect(h.projects.list[1].workspace?.tabs.isEmpty == true)
    }

    @Test func aFolderOnTheCommandLineJoinsTheOthers() throws {
        let h = try WorkspaceHarness()
        try h.open("a.txt")
        let other = try TempDir()
        h.relaunch(arguments: [other.url.path])
        #expect(h.projectNames == [h.dir.url.lastPathComponent, other.url.lastPathComponent])
        #expect(h.projects.workspace.rootURL == other.url)
        // One of the last session comes with its tabs
        h.relaunch(arguments: [h.dir.url.path, try h.dir.file("b.txt").path])
        #expect(h.projects.list.count == 2)
        #expect(h.names == ["a.txt", "b.txt"])
    }

    /// Files alone open without a folder, next to those that were open like that already
    @Test func filesOnTheCommandLineJoinThoseWithoutAFolder() throws {
        let h = try WorkspaceHarness()
        let other = try TempDir()
        h.relaunch(arguments: [try other.file("x.txt").path])
        #expect(h.projectNames == [h.dir.url.lastPathComponent, "No Folder"])
        #expect(h.projects.workspace.rootURL == nil)
        #expect(h.projects.list[0].workspace == nil)
        h.relaunch(arguments: [try other.file("y.txt").path])
        #expect(h.projects.list.count == 2)
        #expect(h.names == ["x.txt", "y.txt"])
    }
}

/// Two projects in one repository. git switches the whole of it, whichever of them asked.
@MainActor
@Suite struct ProjectsBranchTests {
    private let branch = Branch(name: "other", isRemote: false)

    /// The top of a repository as one project, and a folder in it as the other, which is in front
    private func twoInOneRepository(_ h: WorkspaceHarness) async throws -> (inner: Workspace, tab: Tab) {
        h.repository.gitDirectory = h.dir.path(".git").path
        try h.dir.file("web/a.txt", "main\n")
        h.workspace.openFolder(h.dir.url)
        let inner = h.openProject(h.dir.path("web"))
        try await drain { h.workspace.git.topLevel != nil && inner.git.topLevel != nil }
        return (inner, inner.open(h.dir.path("web/a.txt")))
    }

    private func begin(_ h: WorkspaceHarness) async throws {
        #expect(try h.projects.show(h.project(of: h.workspace)))
        h.git.holdsSwitch = true
        h.workspace.switchBranch(branch, drawnFor: h.dir.url)
        try await drain { h.git.switching.arrivals == 1 && h.git.patience.arrivals == 1 }
    }

    private func end(_ h: WorkspaceHarness, held: Bool = true) async throws {
        if held { h.git.switching.release(0) }
        try await drain { !h.projects.list.contains { $0.workspace?.isSwitchingBranch == true } }
    }

    @Test func unsavedEditsInAnotherProjectKeepTheBranch() async throws {
        let h = try WorkspaceHarness(folder: false)
        let (inner, tab) = try await twoInOneRepository(h)
        h.type("x", in: tab)
        #expect(try h.projects.show(h.project(of: h.workspace)))
        h.workspace.switchBranch(branch, drawnFor: h.dir.url)
        await drain()
        #expect(h.git.switched.isEmpty)
        #expect(h.prompts.problems == [.unsavedEditsInOtherProject(branch: "other", project: "web")])
        #expect(inner.save(tab))
        h.workspace.switchBranch(branch, drawnFor: h.dir.url)
        try await drain { h.git.switched == ["other"] }
        try await end(h, held: false)
    }

    /// Edits in a project of another repository are none of git's business there
    @Test func unsavedEditsInAnotherRepositoryDoNotMatter() async throws {
        let h = try WorkspaceHarness(folder: false)
        let other = try TempDir()
        h.repository.gitDirectory = h.dir.path(".git").path
        h.repository.otherGitDirectories = [other.url.path: other.path(".git").path]
        h.workspace.openFolder(h.dir.url)
        let second = h.openProject(other.url)
        let tab = second.open(try other.file("b.txt", "b\n"))
        h.type("x", in: tab)
        try await drain { h.workspace.git.topLevel != nil && second.git.topLevel != nil }
        try await begin(h)
        #expect(h.git.switched == ["other"])
        // Nor do its saves wait
        #expect(second.save(tab))
        #expect(try other.read("b.txt") == "xb\n")
        try await end(h)
    }

    /// Written while git runs, the file could be written once more by git, and the document, which counts as
    /// saved, would follow the disk without a word
    @Test func aSaveInAnotherProjectWaitsForTheSwitch() async throws {
        let h = try WorkspaceHarness(folder: false)
        let (inner, tab) = try await twoInOneRepository(h)
        try await begin(h)
        #expect(try h.projects.show(h.project(of: inner)))
        h.type("x", in: tab)
        inner.perform(.save)
        #expect(try h.dir.read("web/a.txt") == "main\n")
        // One switch at a time, whoever asks
        inner.switchBranch(Branch(name: "third", isRemote: false), drawnFor: h.dir.path("web"))
        #expect(h.git.switched == ["other"])
        // It has taken long: the project with the save that waits asks
        h.git.patience.release(0)
        try await drain { h.prompts.askedToSaveDuringSwitch == ["other"] }
        #expect(try h.dir.read("web/a.txt") == "main\n")
        try await end(h)
        #expect(try h.dir.read("web/a.txt") == "xmain\n")
        #expect(!tab.isDirty)
        #expect(h.prompts.askedToSwitch.isEmpty)
    }

    /// git wrote the file: the save that waited asks, and shows what it asks about
    @Test func aSaveThatWaitedBehindAsksInFront() async throws {
        let h = try WorkspaceHarness(folder: false)
        let (inner, tab) = try await twoInOneRepository(h)
        try await begin(h)
        h.type("x", in: tab)
        inner.save(tab)
        #expect(h.projects.workspace === h.workspace)
        try h.dir.file("web/a.txt", "the other branch\n")
        h.prompts.whileConfirming = { [projects = h.projects] in #expect(projects.workspace === inner) }
        try await end(h)
        #expect(h.prompts.askedToOverwrite == ["a.txt"])
        #expect(try h.dir.read("web/a.txt") == "the other branch\n")
        #expect(tab.isDirty)
    }

    /// The project that asked for the switch can be closed before git has ended. What waits elsewhere is made
    /// all the same.
    @Test func theEndIsHeardThoughTheProjectThatBeganItIsClosed() async throws {
        let h = try WorkspaceHarness(folder: false)
        let (inner, tab) = try await twoInOneRepository(h)
        h.git.refusal = "refused"
        try await begin(h)
        h.type("x", in: tab)
        inner.save(tab)
        #expect(h.projects.close(h.workspace))
        await drain()
        #expect(try h.dir.read("web/a.txt") == "main\n")
        try await end(h)
        #expect(try h.dir.read("web/a.txt") == "xmain\n")
        #expect(h.prompts.problems.isEmpty) // nobody is left whose repository it was
    }

    /// Unsaved edits in both projects while git switches their repository
    private func editsInBoth(_ h: WorkspaceHarness) async throws -> (outer: Tab, inner: Workspace, innerTab: Tab) {
        let (inner, tab) = try await twoInOneRepository(h)
        try await begin(h)
        let outer = try h.open("top.txt", "top\n")
        h.type("x", in: outer)
        h.type("y", in: tab)
        return (outer, inner, tab)
    }

    /// Quitting cannot wait for git. The user is asked once for all projects, and every save that was asked for is
    /// made: when git has ended, or now.
    @Test func quittingDuringASwitchKeepsTheSavesOfAllProjects() async throws {
        for now in [false, true] {
            let h = try WorkspaceHarness(folder: false)
            let (outer, _, tab) = try await editsInBoth(h)
            h.prompts.saveAnswers = [.save, .save]
            h.prompts.saveDuringSwitch = now
            #expect(h.projects.prepareToQuit() == now)
            #expect(h.prompts.askedToSaveDuringSwitch == ["other"])
            #expect(try h.dir.read("top.txt") == (now ? "xtop\n" : "top\n"))
            #expect(try h.dir.read("web/a.txt") == (now ? "ymain\n" : "main\n"))
            try await end(h)
            #expect(try h.dir.read("top.txt") == "xtop\n")
            #expect(try h.dir.read("web/a.txt") == "ymain\n")
            #expect(!outer.isDirty && !tab.isDirty)
            #expect(outer.document?.endedSaves == 1 && tab.document?.endedSaves == 1)
            #expect(h.prompts.askedToSaveDuringSwitch.count == 1)
        }
    }

    /// git ends behind the question: what waited is made then, in every project, and once
    @Test func gitCanEndWhileQuittingAsksWhetherToWait() async throws {
        let h = try WorkspaceHarness(folder: false)
        let (outer, _, tab) = try await editsInBoth(h)
        h.prompts.saveAnswers = [.save, .save]
        h.prompts.saveDuringSwitch = true
        h.prompts.whileConfirmingSave = { [projects = h.projects] in projects.tellAll(.ended) }
        #expect(h.projects.prepareToQuit())
        #expect(outer.document?.endedSaves == 1 && tab.document?.endedSaves == 1)
        #expect(!outer.isDirty && !tab.isDirty)
        try await end(h)
        #expect(outer.document?.endedSaves == 1 && tab.document?.endedSaves == 1)
    }

    /// One that cannot be written keeps the app open. The other was made or is still wanted, and neither is tried
    /// again unasked.
    @Test func aSaveThatIsDeclinedWhileQuittingIsNotTriedAgain() async throws {
        let h = try WorkspaceHarness(folder: false)
        let (outer, _, tab) = try await editsInBoth(h)
        try h.dir.file("web/a.txt", "the other branch\n")
        h.prompts.saveAnswers = [.save, .save]
        h.prompts.saveDuringSwitch = true
        #expect(!h.projects.prepareToQuit())
        #expect(h.prompts.askedToOverwrite == ["a.txt"])
        #expect(!outer.isDirty && tab.isDirty)
        try await end(h)
        #expect(h.prompts.askedToOverwrite == ["a.txt"])
        #expect(try h.dir.read("web/a.txt") == "the other branch\n")
        #expect(tab.isDirty)
    }

    /// The switch takes long, and saves wait in both: that is one question, and its answer goes for both
    @Test func aLongSwitchIsAskedAboutOnceForAllProjects() async throws {
        for now in [false, true] {
            let h = try WorkspaceHarness(folder: false)
            let (outer, inner, tab) = try await editsInBoth(h)
            h.workspace.save(outer)
            inner.save(tab)
            h.prompts.saveDuringSwitch = now
            h.git.patience.release(0)
            try await drain { !h.prompts.askedToSaveDuringSwitch.isEmpty }
            await drain()
            #expect(h.prompts.askedToSaveDuringSwitch == ["other"])
            #expect(!outer.isDirty == now && !tab.isDirty == now)
            if now {
                // Until this switch has ended, nothing waits in either
                h.type("z", in: tab)
                #expect(inner.save(tab))
            } else {
                // The next save asks again, and "now" is for all that wait
                h.prompts.saveDuringSwitch = true
                #expect(inner.save(tab))
                #expect(!outer.isDirty)
                #expect(h.prompts.askedToSaveDuringSwitch.count == 2)
            }
            let ended = (outer.document?.endedSaves, tab.document?.endedSaves)
            try await end(h)
            #expect(outer.document?.endedSaves == ended.0 && tab.document?.endedSaves == ended.1)
        }
    }

    /// The project that asked for the switch can be left before git has ended. It reads its repository when it is
    /// shown again, not behind.
    @Test func theEndOfASwitchReadsNothingBehind() async throws {
        let h = try WorkspaceHarness(folder: false)
        let (inner, _) = try await twoInOneRepository(h)
        try await begin(h)
        #expect(try h.projects.show(h.project(of: inner)))
        await drain()
        let reads = h.repository.folders.filter { $0 == h.dir.url.path }.count
        try await end(h)
        await drain()
        #expect(h.repository.folders.filter { $0 == h.dir.url.path }.count == reads)
        #expect(try h.projects.show(h.project(of: h.workspace)))
        await drain()
        #expect(h.repository.folders.filter { $0 == h.dir.url.path }.count == reads + 1)
    }

    /// A save that waited is made behind. What git says about the file is asked when the project is shown again.
    @Test func aSaveThatIsMadeBehindAsksGitNothing() async throws {
        let h = try WorkspaceHarness(folder: false)
        let (inner, _) = try await twoInOneRepository(h)
        try await begin(h)
        let tab = try h.open("top.txt", "top\n")
        tab.document?.setBlameWanted(true) // as the editor does, which goes on holding the text when nothing follows it
        await drain()
        #expect(h.index.asked.contains("top.txt") && h.index.blamed == ["top.txt"])
        h.type("x", in: tab)
        h.workspace.save(tab)
        #expect(try h.projects.show(h.project(of: inner)))
        h.index.asked = []
        h.index.blamed = []
        try await end(h)
        await drain()
        #expect(try h.dir.read("top.txt") == "xtop\n")
        #expect(!h.index.asked.contains("top.txt"))
        #expect(h.index.blamed.isEmpty)
        #expect(try h.projects.show(h.project(of: h.workspace)))
        await drain()
        #expect(h.index.asked.filter { $0 == "top.txt" }.count == 1)
    }

    /// A project that is opened while git runs waits as well
    @Test func aProjectThatComesDuringTheSwitchWaitsToo() async throws {
        let h = try WorkspaceHarness(folder: false)
        h.repository.gitDirectory = h.dir.path(".git").path
        try h.dir.file("web/a.txt", "main\n")
        h.workspace.openFolder(h.dir.url)
        try await drain { h.workspace.git.topLevel != nil }
        try await begin(h)
        let inner = h.openProject(h.dir.path("web"))
        let tab = inner.open(h.dir.path("web/a.txt"))
        h.type("x", in: tab)
        inner.save(tab)
        #expect(try h.dir.read("web/a.txt") == "main\n")
        try await end(h)
        #expect(try h.dir.read("web/a.txt") == "xmain\n")
    }
}
