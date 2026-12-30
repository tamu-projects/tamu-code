import AppKit
import Testing
import TamuCore
@testable import TamuCode

/// Stands in for the screen: keeps what was asked of it
@MainActor
private final class RecordingPresenter: WindowPresenter {
    var presented: [ObjectIdentifier] = []
    var places: [CGPoint?] = []
    var dismissed: [ObjectIdentifier] = []
    /// The window whose title bar is under the pointer
    var under: Projects?

    var whenPresented: ((Projects) -> Void)?
    func present(_ window: Projects, at place: CGPoint?) {
        presented.append(ObjectIdentifier(window))
        places.append(place)
        whenPresented?(window)
    }
    func dismiss(_ window: Projects) { dismissed.append(ObjectIdentifier(window)) }
    func frame(of window: Projects) -> String? { "frame of \(window.name(of: window.front))" }
    func window(withTitleBarAt place: CGPoint, behind front: Projects?) -> Projects? { under === front ? nil : under }
    /// The windows that one can see through
    var seeThrough: Set<ObjectIdentifier> = []
    func setSeeThrough(_ isSeeThrough: Bool, _ window: Projects) {
        if isSeeThrough { seeThrough.insert(ObjectIdentifier(window)) } else { seeThrough.remove(ObjectIdentifier(window)) }
    }
}

/// Several windows. `projects` of the harness is the one that was there first.
@MainActor
@Suite struct WindowsTests {
    private let h: WorkspaceHarness
    private let other: TempDir
    private let screen = RecordingPresenter()

    init() throws {
        h = try WorkspaceHarness()
        other = try TempDir()
        h.windows.presenter = screen
    }

    private var windows: Windows { h.windows }
    private func folders(_ window: Projects) -> [URL?] { window.tabs.map(\.folder) }

    /// The first window with two projects, the second of which goes to a window of its own
    private func apart() throws -> (window: Projects, workspace: Workspace) {
        #expect(h.projects.open(other.url))
        let project = h.projects.front, workspace = h.projects.workspace
        #expect(windows.move(project, to: nil))
        let window = try #require(windows.list.last)
        #expect(window !== h.projects && window.workspace === workspace)
        return (window, workspace)
    }

    // MARK: - From window to window

    @Test func aProjectGoesToAWindowOfItsOwnWithAllThatIsOpenInIt() throws {
        let tab = try h.open("a.txt", "text\n")
        try h.open("b.txt")
        h.workspace.activate(tab)
        h.type("mine ", in: tab)
        tab.document?.undoManager.registerUndo(withTarget: h.editor) { _ in }
        #expect(h.projects.open(other.url))
        let second = h.projects.workspace, project = try #require(h.projects.list.first)

        windows.drop(project, at: CGPoint(x: 300, y: 400))
        #expect(windows.list.count == 2)
        let window = windows.current
        #expect(window !== h.projects)
        #expect(folders(window) == [h.dir.url] && folders(h.projects) == [other.url])
        #expect(window.workspace === h.workspace && h.projects.workspace === second)
        // Both are shown, each in its window
        #expect(h.workspace.isInFront && second.isInFront)
        #expect(h.workspace.activeTab === tab && h.names == ["a.txt", "b.txt"])
        #expect(tab.isDirty && tab.document?.storage.string == "mine text\n")
        #expect(tab.document?.undoManager.canUndo == true)
        #expect(h.prompts.askedToSave.isEmpty)
        #expect(try h.dir.read("a.txt") == "text\n")
        // The editor and the viewers of the window it was in have nothing of it any more
        #expect(h.editor.letGo == ["a.txt", "b.txt"])
        #expect(h.viewers.discarded == ["a.txt", "b.txt"])
        #expect(screen.presented == [ObjectIdentifier(window)])
        #expect(screen.places == [CGPoint(x: 300, y: 400)])
    }

    @Test func aProjectThatIsAloneInItsWindowStaysThere() throws {
        let project = h.projects.front
        #expect(!windows.move(project, to: nil))
        #expect(windows.list.count == 1 && h.projects.front === project)
        #expect(screen.presented.isEmpty)
    }

    @Test func aProjectIsDroppedOnTheTitleBarOfAnotherWindow() throws {
        let (window, second) = try apart()
        let third = try TempDir()
        #expect(window.open(third.url))
        // On its own title bar nothing happens
        screen.under = window
        windows.drop(window.front, at: .zero)
        #expect(folders(window) == [other.url, third.url])

        screen.under = h.projects
        windows.drop(window.front, at: .zero)
        #expect(folders(window) == [other.url])
        #expect(folders(h.projects) == [h.dir.url, third.url])
        #expect(windows.current === h.projects && h.projects.workspace.rootURL == third.url)
        #expect(window.workspace === second && second.isInFront)
        #expect(!h.workspace.isInFront)
        #expect(screen.places.last == .some(nil)) // the window stays where it is

        // The last one takes the window with it
        #expect(windows.move(window.front, to: h.projects))
        #expect(windows.list.count == 1)
        #expect(screen.dismissed == [ObjectIdentifier(window)])
        #expect(folders(h.projects) == [h.dir.url, third.url, other.url])
        #expect(h.projects.workspace === second)
    }

    /// The project in front in the window it goes to has a name that is being typed, and what is wrong with it is
    /// reported on the way. Behind that the window is closed, or the project goes on to another one.
    @Test(arguments: ["closed", "closed, another left", "moved on"], [false, true])
    func theWindowAProjectGoesToIsClosedOnTheWay(what: String, toTheFirst: Bool) throws {
        let third = try TempDir(), (second, _) = try apart()
        if what != "closed" { windows.openApart([third.url]) }
        let last = windows.list.last!, beside = what == "closed" ? nil : last
        let (from, target) = toTheFirst ? (second, h.projects) : (h.projects, second)
        let project = from.front, edit = target.workspace.treeEdit, folder = try #require(target.workspace.rootURL)
        h.type("mine ", in: try #require(from.workspace.open(try (toTheFirst ? other : h.dir).file("a.txt", "text\n"))))
        try Data().write(to: folder.appendingPathComponent("b.txt"))
        edit.begin(.newFile, at: folder, drawnFor: folder)
        edit.text = "b.txt"
        h.prompts.saveAnswers = [.save]
        var asked = false
        h.prompts.whileReporting = { [windows] in
            guard !asked else { return }
            asked = true
            if what == "moved on" { windows.move(project, to: beside) } else { #expect(windows.close(target)) }
        }
        windows.move(project, to: target)
        #expect(asked && h.prompts.problems == [.nameTaken("b.txt")])
        func check(_ when: String) throws {
            #expect(!windows.list.isEmpty, "\(when)")
            #expect(windows.list.contains { $0 === windows.current }, "\(when)")
            #expect(Set(windows.list.map(ObjectIdentifier.init)).count == windows.list.count, "\(when)")
            windows.save()
            let first = try #require(SessionStore(defaults: h.scratch.defaults).load())
            let roots = ([first] + (first.others ?? [])).flatMap { $0.projects.compactMap(\.rootPath) }
            #expect(roots.sorted() == windows.list.flatMap { $0.tabs.compactMap { $0.folder?.path } }.sorted(), "\(when)")
        }
        try check("at once")
        if what == "moved on" { #expect(windows.current === beside) }
        // The system makes a window key again that it still shows, and one can be called back from the menu
        windows.becameKey(target)
        try check("key again")
        let later = try TempDir()
        #expect(windows.current.open(later.url))
        try check("in use again")
        #expect(windows.prepareToQuit())
    }

    /// A window is moved by the name of its only project, and let go of with the pointer on the title bar of another
    @Test func aWindowWithOneProjectJoinsTheOneItIsDroppedOn() throws {
        let (window, second) = try apart()
        let project = window.front
        var isHeld = true
        let join = WindowJoin(pointer: { .zero }, isHeld: { isHeld })
        /// One drag; what it comes over, one after the other
        func drag(over places: [Projects?]) {
            isHeld = true
            for place in places {
                screen.under = place
                join.begin(project, in: window) // the gesture says so at every move
                join.follow(project, in: window)
            }
        }
        func letGo() {
            isHeld = false
            join.follow(project, in: window)
            #expect(screen.seeThrough.isEmpty)
        }
        // Nowhere, and past another window
        drag(over: [nil])
        letGo()
        drag(over: [nil, h.projects])
        #expect(screen.seeThrough == [ObjectIdentifier(window)])
        drag(over: [nil])
        #expect(screen.seeThrough.isEmpty)
        letGo()
        // It lay over the other window from the start: clicked, or moved a little
        drag(over: [h.projects, h.projects])
        #expect(screen.seeThrough.isEmpty)
        letGo()
        #expect(windows.list.count == 2 && screen.dismissed.isEmpty)
        // Right over to a third one, which is not the one it lay over
        let beside = try TempDir()
        windows.openApart([beside.url])
        let last = windows.current
        drag(over: [last, h.projects])
        #expect(screen.seeThrough == [ObjectIdentifier(window)])
        drag(over: [nil])
        letGo()
        #expect(windows.close(last))
        screen.dismissed = []
        // Another project came into it on the way
        let third = try TempDir()
        drag(over: [nil, h.projects])
        #expect(window.open(third.url))
        letGo()
        #expect(windows.list.count == 2)
        #expect(window.close(window.front))

        drag(over: [h.projects, nil, h.projects])
        #expect(screen.seeThrough == [ObjectIdentifier(window)])
        letGo()
        #expect(windows.list.count == 1 && screen.dismissed == [ObjectIdentifier(window)])
        #expect(folders(h.projects) == [h.dir.url, other.url])
        #expect(windows.current === h.projects && h.projects.workspace === second)
    }

    /// Its workspace now belongs to the other window: what it asks for happens there
    @Test func aProjectThatWasMovedActsInItsNewWindow() throws {
        let (window, second) = try apart()
        let editor = RecordingEditor()
        window.editor = editor
        second.open(try other.file("b.txt", "one\ntwo\n"), line: 2)
        #expect(editor.revealed == ["b.txt:2:0:0"])
        #expect(h.editor.revealed.isEmpty)
        second.perform(.closeProject)
        #expect(window.tabs.isEmpty)
        #expect(folders(h.projects) == [h.dir.url])
    }

    /// A folder that cannot be read keeps its tab where it is, as when it is clicked
    @Test func aProjectThatCannotBeReadStays() throws {
        let gone = other.path("gone")
        try FileManager.default.createDirectory(at: gone, withIntermediateDirectories: true)
        #expect(h.projects.open(gone))
        #expect(h.projects.show(h.projects.list[0]))
        h.relaunch()
        h.windows.presenter = screen
        try FileManager.default.removeItem(at: gone)
        #expect(!windows.move(h.projects.list[1], to: nil))
        #expect(h.prompts.problems == [.projectUnreadable(name: "gone")])
        #expect(windows.list.count == 1 && h.projects.list.count == 2)
    }

    /// The question about a name that was being typed comes up while the project is left, and Finder gives it a
    /// window of its own behind that. It is in front there: leaving the first window does not go on with it.
    @Test func aProjectThatMovesBehindTheQuestionOnTheWayIsInFrontInItsWindow() throws {
        #expect(h.projects.open(other.url))
        let second = h.projects.workspace
        #expect(h.projects.show(h.projects.list[0]))
        h.type("x", in: try h.open("a.txt"))
        h.workspace.treeEdit.begin(.rename, at: h.dir.path("a.txt"), drawnFor: h.dir.url)
        h.workspace.treeEdit.text = "b.txt"
        h.prompts.whileAsking = { [windows, h] _ in windows.openApart([h.dir.url]) }
        #expect(h.projects.show(h.projects.list[1]))
        #expect(h.prompts.askedToSave == ["a.txt"])
        #expect(windows.list.map(\.workspace).map(ObjectIdentifier.init) == [second, h.workspace].map(ObjectIdentifier.init))
        #expect(second.isInFront && h.workspace.isInFront)
    }

    // MARK: - Opening

    /// Wherever a folder is open, it is shown there: it is never open twice
    @Test func aFolderIsOpenInOneWindowOnly() throws {
        let (window, second) = try apart()
        #expect(windows.current === window)
        #expect(window.open(h.dir.url))
        #expect(windows.current === h.projects)
        #expect(folders(window) == [other.url] && folders(h.projects) == [h.dir.url])
        #expect(screen.presented.last == ObjectIdentifier(h.projects))

        // A file goes to its project, in whatever window
        windows.openExternal([try other.file("b.txt")])
        #expect(windows.current === window)
        #expect(second.tabs.map(\.name) == ["b.txt"] && h.workspace.tabs.isEmpty)
        // Another folder opens in the current window
        let third = try TempDir()
        windows.openExternal([third.url])
        #expect(folders(window) == [other.url, third.url])
    }

    /// The second item in Finder's menu
    @Test func aFolderIsOpenedInAWindowOfItsOwn() throws {
        windows.openApart([other.url])
        #expect(windows.list.count == 2)
        let window = windows.current
        #expect(folders(window) == [other.url] && folders(h.projects) == [h.dir.url])
        #expect(screen.presented == [ObjectIdentifier(window)])
        // It has one already
        windows.becameKey(h.projects)
        windows.openApart([other.url])
        #expect(windows.list.count == 2 && windows.current === window)

        // One that is a tab among others gets it, with what is open in it
        let third = try TempDir()
        #expect(window.open(third.url))
        window.workspace.open(try third.file("c.txt"))
        let workspace = window.workspace
        windows.openApart([third.url])
        #expect(windows.list.count == 3 && windows.current.workspace === workspace)
        #expect(workspace.tabs.map(\.name) == ["c.txt"])
        #expect(folders(window) == [other.url])
        // No window for a folder that is not there, and the user is told
        windows.openApart([other.path("gone")])
        #expect(windows.list.count == 3)
        #expect(h.prompts.problems == [.projectUnreadable(name: "gone")])
    }

    /// The folder could not be read at launch, and its tab is the only one. By now it can be.
    @Test func aFolderThatIsAloneInItsWindowIsShownThere() throws {
        let away = other.path("away"), folder = try other.folder("folder")
        #expect(h.projects.open(folder))
        #expect(windows.move(h.projects.front, to: nil))
        try FileManager.default.moveItem(at: folder, to: away)
        windows.becameKey(h.projects)
        h.relaunch()
        let window = windows.list[1]
        #expect(folders(window).map(\.?.path) == [folder.path] && window.workspace.rootURL == nil)
        try FileManager.default.moveItem(at: away, to: folder)
        windows.openApart([folder])
        #expect(windows.list.count == 2 && windows.current === window)
        #expect(window.workspace.rootURL?.path == folder.path)
    }

    @Test func aWindowWithNothingInItTakesTheFolder() throws {
        let h = try WorkspaceHarness(folder: false)
        h.windows.openApart([other.url])
        #expect(h.windows.list.count == 1)
        #expect(h.projects.workspace.rootURL == other.url)
    }

    @Test func keysAreAboutTheCurrentWindow() throws {
        let (window, second) = try apart()
        let dispatcher = ShortcutDispatcher(windows: windows)
        second.open(try other.file("b.txt"))
        let tab = try h.open("a.txt")
        let close = KeyBinding("w")
        windows.becameKey(h.projects)
        #expect(dispatcher.dispatch(close, isComposing: false))
        #expect(!h.workspace.tabs.contains { $0 === tab } && second.tabs.count == 1)
        windows.becameKey(window)
        #expect(dispatcher.dispatch(close, isComposing: false))
        #expect(second.tabs.isEmpty)
    }

    // MARK: - Closing and quitting

    /// Every question is asked before anything is saved, and "cancel" keeps the window
    @Test func closingAWindowAsksAboutItsProjectsOnly() throws {
        let (window, second) = try apart()
        let third = try TempDir()
        h.type("x", in: try h.open("a.txt"))
        h.type("x", in: second.open(try other.file("b.txt", "b\n")))
        #expect(window.open(third.url))
        h.type("x", in: window.workspace.open(try third.file("c.txt", "c\n")))

        h.prompts.saveAnswers = [.save, .cancel]
        #expect(!windows.close(window))
        #expect(h.prompts.askedToSave == ["c.txt", "b.txt"])
        #expect(try third.read("c.txt") == "c\n")
        #expect(windows.list.count == 2 && window.tabs.count == 2)

        h.prompts.askedToSave = []
        h.prompts.saveAnswers = [.save, .discard]
        #expect(windows.close(window))
        #expect(Set(h.prompts.askedToSave) == ["b.txt", "c.txt"])
        // The one that was asked about last before is in front now, and is asked about first
        #expect(try other.read("b.txt") == "xb\n")
        #expect(try third.read("c.txt") == "c\n")
        #expect(windows.list.count == 1 && windows.current === h.projects)
        #expect(screen.dismissed == [ObjectIdentifier(window)])
        #expect(second.rootURL == nil) // nothing of it goes on
        #expect(h.workspace.tabs.first?.isDirty == true)
    }

    /// What Finder opens in the window while the question is up was not asked about
    @Test func aFileThatIsOpenedBehindTheQuestionKeepsTheWindow() throws {
        let (window, second) = try apart()
        h.type("x", in: second.open(try other.file("b.txt", "b\n")))
        let late = try other.file("late.txt")
        h.prompts.whileAsking = { [windows] _ in windows.openExternal([late]) }
        h.prompts.saveAnswers = [.save]
        #expect(!windows.close(window))
        #expect(windows.list.count == 2)
        #expect(second.tabs.map(\.name) == ["b.txt", "late.txt"])
        #expect(try other.read("b.txt") == "xb\n")
    }

    /// The name that is being typed in the file tree is used when a window is closed, as with a project
    @Test func aNameThatIsBeingTypedIsUsedWhenTheWindowIsClosed() throws {
        let (window, second) = try apart()
        second.treeEdit.begin(.newFile, at: other.url, drawnFor: other.url)
        second.treeEdit.text = "new.txt"
        #expect(windows.close(window))
        #expect(try other.entries() == ["new.txt"])
    }

    /// What is wrong with that name is reported, and what is opened behind the report nobody was asked about
    @Test func aFileThatIsOpenedBehindTheReportAboutANameKeepsTheWindow() throws {
        let (window, second) = try apart()
        second.open(try other.file("b.txt"))
        let late = try other.file("late.txt")
        second.treeEdit.begin(.newFile, at: other.url, drawnFor: other.url)
        second.treeEdit.text = "b.txt"
        h.prompts.whileReporting = { [windows] in windows.openExternal([late]) }
        #expect(!windows.close(window))
        #expect(h.prompts.problems == [.nameTaken("b.txt")])
        #expect(windows.list.count == 2 && screen.dismissed.isEmpty)
        #expect(second.tabs.map(\.name) == ["late.txt"])
        #expect(windows.close(window))
        #expect(windows.list.count == 1)
    }

    /// A folder that is in the window already is only shown then, or is in front all the time: it is asked for all the
    /// same. So is a file that has a tab, behind the question about another one.
    @Test(arguments: ["report, behind", "report, in front", "question", "question, a file"])
    func aFolderOfTheWindowThatIsAskedForKeepsIt(when: String) throws {
        let (window, second) = try apart(), third = try TempDir()
        #expect(window.open(third.url))
        let edit = window.workspace.treeEdit
        if when.hasPrefix("question") {
            h.type("x", in: window.workspace.open(try third.file("a.txt")))
            let tab = window.workspace.open(try third.file("b.txt"))
            h.prompts.saveAnswers = [.discard]
            h.prompts.whileAsking = { [windows, other] _ in windows.openExternal([when == "question" ? other.url : tab.url]) }
        } else {
            try third.file("b.txt")
            edit.begin(.newFile, at: third.url, drawnFor: third.url)
            edit.text = "b.txt"
            h.prompts.whileReporting = { [windows, other] in windows.openExternal([when == "report, behind" ? other.url : third.url]) }
        }
        #expect(!windows.close(window))
        #expect(windows.list.count == 2 && screen.dismissed.isEmpty)
        #expect(folders(window) == [other.url, third.url])
        #expect((window.workspace === second) == ["report, behind", "question"].contains(when))
        if when.hasPrefix("question") { #expect(window.list[1].workspace?.tabs.count == 2) }
        h.prompts.whileAsking = nil
        h.prompts.saveAnswers = [.discard]
        #expect(windows.close(window))
    }

    /// The same for a folder. It takes the place of a project that has lost its last file by then.
    @Test func aFolderThatIsOpenedBehindTheReportAboutANameKeepsTheWindow() throws {
        let h = try WorkspaceHarness(folder: false), windows = h.windows, late = try TempDir(), beside = try TempDir()
        let loose = h.workspace.open(try h.dir.file("loose.txt"))
        h.type("x", in: loose)
        #expect(h.projects.open(other.url))
        try other.file("b.txt")
        let edit = h.projects.workspace.treeEdit
        windows.openApart([beside.url])
        windows.becameKey(h.projects)
        edit.begin(.newFile, at: other.url, drawnFor: other.url)
        edit.text = "b.txt"
        h.prompts.saveAnswers = [.discard]
        h.prompts.whileReporting = { windows.openExternal([late.url]) }
        #expect(!windows.close(h.projects))
        #expect(h.prompts.askedToSave == ["loose.txt"] && h.prompts.problems == [.nameTaken("b.txt")])
        #expect(windows.list.count == 2 && h.projects.workspace.rootURL == late.url)
    }

    /// The folder of the project a file belongs to cannot be read. The file opens in the same window all the same,
    /// whatever comes to the front while that is reported.
    @Test func aFileOfAProjectThatCannotBeReadOpensInItsWindow() throws {
        let gone = try TempDir(), file = try gone.file("loose.txt"), folder = try gone.folder("folder")
        let (window, _) = try apart()
        #expect(window.open(folder))
        window.workspace.open(file)
        #expect(window.show(window.list[0]))
        windows.becameKey(h.projects)
        h.relaunch()
        try FileManager.default.removeItem(at: folder)
        let back = windows.list[1]
        #expect(back.list[1].workspace == nil)
        h.prompts.whileReporting = { [windows, h] in windows.bringForward(h.projects) }
        windows.openExternal([file])
        #expect(h.prompts.problems == [.projectUnreadable(name: "folder")])
        #expect(back.workspace.tabs.map(\.name) == ["loose.txt"] && h.projects.workspace.tabs.isEmpty)
    }

    /// The project the file belongs to gets a window of its own while the one in front of it is being left. The file
    /// goes along.
    @Test func aFileFollowsItsProjectToAnotherWindow() throws {
        #expect(h.projects.open(other.url))
        let second = h.projects.workspace, file = try other.file("b.txt")
        #expect(h.projects.show(h.projects.list[0]))
        h.type("x", in: try h.open("a.txt"))
        h.workspace.treeEdit.begin(.rename, at: h.dir.path("a.txt"), drawnFor: h.dir.url)
        h.workspace.treeEdit.text = "c.txt"
        h.prompts.whileAsking = { [windows, other] _ in windows.openApart([other.url]) }
        windows.openExternal([file])
        #expect(h.prompts.askedToSave == ["a.txt"] && windows.list.count == 2)
        #expect(second.tabs.map(\.name) == ["b.txt"] && !h.workspace.tabs.contains { $0.name == "b.txt" })
        #expect(windows.current.workspace === second)
    }

    /// A text that its encoding cannot take: the user sees which file it is about, whatever window that is in
    @Test func theQuestionAboutAnEncodingShowsItsFile() throws {
        let (window, second) = try apart()
        let latin = other.path("latin.txt")
        try Data([0x63, 0x61, 0x66, 0xE9, 0x0A]).write(to: latin)
        let tab = second.open(latin)
        second.open(try other.file("b.txt"))
        h.type("日本語", in: tab)
        windows.becameKey(h.projects)
        h.prompts.saveAsUTF8 = true
        h.prompts.whileConfirmingUTF8 = { [windows] in
            #expect(windows.current === window && second.activeTab === tab)
        }
        #expect(second.save(tab))
        #expect(h.prompts.askedToSaveAsUTF8 == ["latin.txt"])
    }

    /// The window of the app's scene cannot be made again: it goes out of sight, and is the next one that is needed
    @Test func theFirstWindowComesBackWhenAnotherIsNeeded() throws {
        let (window, second) = try apart()
        #expect(windows.close(h.projects))
        #expect(windows.list.count == 1 && windows.current === window)
        #expect(screen.dismissed == [ObjectIdentifier(h.projects)])
        #expect(h.projects.tabs.isEmpty)
        // The last one is not closed: that is quitting
        #expect(!windows.close(window))
        #expect(second.rootURL == other.url)

        // It is the first in the session as well, being the one that was used last
        windows.openApart([h.dir.url])
        #expect(windows.current === h.projects && folders(h.projects) == [h.dir.url])
        let saved = try #require(SessionStore(defaults: h.scratch.defaults).load())
        #expect(saved.projects.map(\.rootPath) == [h.dir.url.path])
        #expect(saved.others?.map(\.frame) == ["frame of \(other.url.lastPathComponent)"])
        // The user calls it back from the Window menu
        #expect(windows.close(h.projects))
        windows.becameKey(h.projects)
        #expect(windows.list.map(ObjectIdentifier.init) == [h.projects, window].map(ObjectIdentifier.init))
        #expect(windows.current === h.projects)
    }

    @Test func quittingAsksAboutAllWindowsBeforeItSavesAny() throws {
        let (window, second) = try apart()
        h.type("x", in: try h.open("a.txt", "a\n"))
        h.type("x", in: second.open(try other.file("b.txt", "b\n")))
        h.prompts.saveAnswers = [.save, .cancel]
        #expect(!windows.prepareToQuit())
        #expect(h.prompts.askedToSave == ["b.txt", "a.txt"])
        #expect(try other.read("b.txt") == "b\n")
        // The question was about a file of the other window, which came to the front for it
        #expect(windows.current === h.projects)
        #expect(screen.presented.last == ObjectIdentifier(h.projects))

        windows.becameKey(window)
        h.prompts.saveAnswers = [.save, .save]
        #expect(windows.prepareToQuit())
        #expect(try other.read("b.txt") == "xb\n")
        #expect(try h.dir.read("a.txt") == "xa\n")
    }

    /// The project in front got a window of its own behind the question. What is left in its window shows something.
    @Test func quittingComesBackToAWindowWhoseProjectWentAway() throws {
        #expect(h.projects.open(other.url))
        h.type("x", in: h.projects.workspace.open(try other.file("b.txt", "b\n")))
        h.prompts.saveAnswers = [.save]
        h.prompts.whileAsking = { [windows, other] _ in windows.openApart([other.url]) }
        #expect(windows.prepareToQuit())
        #expect(windows.list.count == 2)
        h.relaunch()
        #expect(windows.list.allSatisfy { $0.workspace.rootURL != nil })
    }

    // MARK: - The session

    /// At the launch nobody can say where the windows are, and each one has the keyboard for a moment when it is put on
    /// the screen. Whenever the app ends, the session says where they were, and which was used last.
    @Test func theLaunchKeepsWhatTheSessionSays() throws {
        let third = try TempDir()
        let (_, _) = try apart()
        windows.openApart([third.url])
        func saved() throws -> [String] {
            let first = try #require(SessionStore(defaults: h.scratch.defaults).load())
            return ([first] + (first.others ?? [])).map { "\($0.projects[0].rootPath ?? "") \($0.frame ?? "nowhere")" }
        }
        let before = try saved()
        #expect(before == [third, other, h.dir].map { "\($0.url.path) frame of \($0.url.lastPathComponent)" })
        h.relaunch()
        #expect(try saved() == before)
        h.windows.presenter = screen
        var during: [[String]] = []
        screen.whenPresented = { [windows] window in
            windows.becameKey(window)
            if let now = try? saved() { during.append(now) }
        }
        windows.presentOthers()
        #expect(during == [before, before, before])
        #expect(try saved() == before && windows.current === h.projects)
    }

    @Test func theWindowsComeBack() throws {
        let third = try TempDir()
        try h.open("a.txt")
        let (window, second) = try apart()
        second.open(try other.file("b.txt"))
        #expect(window.open(third.url))
        #expect(window.show(window.list[0]))

        // What was in the window that was used last is in the first now, and that goes where the other one was
        h.relaunch()
        h.windows.presenter = screen
        #expect(windows.list.count == 2 && windows.current === h.projects)
        #expect(folders(h.projects) == [other.url, third.url] && h.names == ["b.txt"])
        #expect(h.projects.savedFrame == "frame of \(other.url.lastPathComponent)")
        #expect(h.projects.list[1].workspace == nil) // read when it is shown
        let back = windows.list[1]
        #expect(folders(back) == [h.dir.url])
        #expect(back.workspace.tabs.map(\.name) == ["a.txt"])
        #expect(back.savedFrame == "frame of \(h.dir.url.lastPathComponent)")
        // On the screen behind the first
        screen.presented = []
        windows.presentOthers()
        #expect(screen.presented == [back, h.projects].map(ObjectIdentifier.init))

        // A window that was closed does not come back. The one that is left is the first then.
        #expect(windows.close(h.projects))
        h.relaunch()
        #expect(windows.list.count == 1)
        #expect(folders(h.projects) == [h.dir.url])
    }

    /// Going to a window is enough: the app can end in other ways than by quitting. Behind the one in front they lie as
    /// they did, and a window that is closed gives way to the one before it.
    @Test func theWindowThatWasUsedLastComesBackInFront() throws {
        let third = try TempDir()
        let (second, _) = try apart()
        windows.openApart([third.url])
        let last = windows.current
        #expect(folders(last) == [third.url])
        windows.becameKey(h.projects)
        windows.becameKey(second)
        func saved() throws -> [String?] {
            let first = try #require(SessionStore(defaults: h.scratch.defaults).load())
            return ([first] + (first.others ?? [])).map(\.projects[0].rootPath)
        }
        #expect(try saved() == [other, h.dir, third].map(\.url.path))
        screen.presented = []
        windows.presentOthers()
        #expect(screen.presented == [last, h.projects, second].map(ObjectIdentifier.init))

        #expect(windows.close(second))
        #expect(windows.current === h.projects)
        #expect(try saved() == [h.dir, third].map(\.url.path))
        h.relaunch()
        #expect(folders(windows.current) == [h.dir.url] && windows.current === h.projects)
    }

    /// A question brings the window forward that it is about. The next launch comes back to where the user was all the
    /// same, unless the user stays.
    @Test func quittingComesBackToTheWindowTheUserWasIn() throws {
        let (window, second) = try apart()
        h.type("x", in: try h.open("a.txt", "a\n"))
        windows.becameKey(window)
        h.prompts.saveAnswers = [.save]
        #expect(windows.prepareToQuit())
        #expect(h.prompts.askedToSave == ["a.txt"] && windows.current === h.projects)
        h.relaunch()
        #expect(windows.current.workspace.rootURL == second.rootURL)
    }

    /// A folder on the command line is shown in the window it was in
    @Test func theCommandLineFindsTheFolderInItsWindow() throws {
        let (_, _) = try apart()
        windows.becameKey(h.projects)
        h.relaunch(arguments: [other.url.path])
        #expect(windows.list.count == 2)
        #expect(windows.current === windows.list[1])
        #expect(folders(h.projects) == [h.dir.url] && folders(windows.list[1]) == [other.url])
    }

    /// The first window goes on showing what it did, now and on the next launch, unless what is named goes there
    @Test(arguments: [false, true])
    func theFirstWindowKeepsWhatItShowed(withAFile: Bool) throws {
        let third = try TempDir()
        #expect(h.projects.open(third.url))
        let (window, _) = try apart()
        #expect(h.projects.workspace.rootURL == third.url && folders(window) == [other.url])
        windows.becameKey(h.projects)
        let file = try other.file("b.txt")
        h.relaunch(arguments: [other.url.path] + (withAFile ? [file.path] : []))
        #expect(folders(h.projects) == [h.dir.url, third.url])
        #expect(h.projects.workspace.rootURL == third.url && h.projects.workspace.tabs.isEmpty)
        #expect(windows.current.workspace.tabs.map(\.name) == (withAFile ? ["b.txt"] : []))
        windows.becameKey(h.projects)
        h.relaunch()
        #expect(h.projects.workspace.rootURL == third.url)

        // A folder that is not open yet takes its place; the one it showed is not even read
        let fourth = try TempDir()
        h.relaunch(arguments: [fourth.url.path])
        #expect(h.projects.workspace.rootURL == fourth.url && h.projects.list[1].workspace == nil)
    }

    /// The folders of each window in the session as it is kept
    private func saved() throws -> [[String?]] {
        let first = try #require(SessionStore(defaults: h.scratch.defaults).load())
        return ([first] + (first.others ?? [])).map { $0.projects.map(\.rootPath) }
    }

    /// Whichever of the windows comes first
    private static func sorted(_ windows: [[String?]]) -> [[String?]] { windows.sorted { ($0[0] ?? "") < ($1[0] ?? "") } }

    /// Never a state from half way: the project would be in none of the windows, or in both
    @Test func theSessionNeverLosesAProjectOnItsWay() throws {
        let (window, _) = try apart()
        // The window that was used last comes first: the new one
        #expect(try saved() == [[other.url.path], [h.dir.url.path]])
        var written: Set<[[String?]]> = []
        let token = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: h.scratch.defaults, queue: nil) { _ in
            MainActor.assumeIsolated {
                if let now = try? saved() { written.insert(Self.sorted(now)) }
            }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        #expect(windows.move(window.front, to: h.projects))
        #expect(windows.move(h.projects.front, to: nil))
        let together = [[h.dir.url.path, other.url.path]], apart = [[h.dir.url.path], [other.url.path]]
        #expect(written == [together, Self.sorted(apart)])
        #expect(try saved() == apart.reversed())
        #expect(windows.move(windows.current.front, to: h.projects))
        #expect(try saved() == together)
    }

    // MARK: - What all windows hear of

    /// The save fails in one window while the file of another is asked about. That one comes later, and its text is
    /// nowhere else.
    @Test func quittingAsksAboutASaveThatFailedInAnotherWindow() async throws {
        let h = try WorkspaceHarness(folder: false), windows = h.windows
        h.repository.gitDirectory = h.dir.path(".git").path
        h.workspace.openFolder(try h.dir.folder("one"))
        let folder = try h.dir.folder("web")
        #expect(h.projects.open(folder))
        let inner = h.projects.workspace
        #expect(windows.move(h.projects.front, to: nil))
        try await drain { h.workspace.git.topLevel != nil && inner.git.topLevel != nil }
        let clean = inner.open(try h.dir.file("web/b.txt", "main\n")), edited = h.workspace.open(try h.dir.file("one/a.txt", "main\n"))
        h.git.holdsSwitch = true
        h.prompts.switchRepository = true
        inner.switchBranch(Branch(name: "other", isRemote: false), drawnFor: h.dir.path("web"))
        try await drain { h.git.switching.arrivals == 1 }
        try FileManager.default.removeItem(at: h.dir.path("web/b.txt"))
        windows.appBecameActive()
        #expect(!inner.save(clean))
        try h.dir.file("web/b.txt", "main\n")
        h.type("x", in: edited)
        windows.becameKey(h.projects)
        h.prompts.saveAnswers = [.discard, .cancel]
        h.prompts.whileAsking = { tab in
            guard tab === edited else { return }
            try? FileManager.default.removeItem(at: folder)
            windows.tellAll(.ended)
        }
        #expect(!windows.prepareToQuit())
        #expect(h.prompts.askedToSave == ["a.txt", "b.txt"])
        #expect(inner.tabs.count == 1 && clean.document?.storage.string == "main\n")
        h.git.switching.release(0)
        await drain()
    }

    /// How a window comes to have a project of the repository that git is switching
    enum Arrival: CaseIterable {
        /// A window that is made now
        case new
        /// The first one, which was closed before git began and is used again
        case usedAgain
        /// The same, called back from the Window menu
        case calledBack
        /// The first one, which was closed while git ran, and comes back when it has ended
        case usedAfterwards
    }

    /// git may write a file after a save did: whatever window the project is in, and however that came about, a save
    /// waits until git has ended, and is made then
    @Test(arguments: Arrival.allCases)
    func aSaveInAWindowThatComesDuringTheSwitchWaits(arrival: Arrival) async throws {
        let h = try WorkspaceHarness(folder: false), windows = h.windows
        h.repository.gitDirectory = h.dir.path(".git").path
        h.workspace.openFolder(try h.dir.folder("one"))
        #expect(h.projects.open(try h.dir.folder("web")))
        let inner = h.projects.workspace
        #expect(windows.move(h.projects.front, to: nil))
        try await drain { h.workspace.git.topLevel != nil && inner.git.topLevel != nil }
        if arrival == .usedAgain || arrival == .calledBack { #expect(windows.close(h.projects)) }

        h.git.holdsSwitch = true
        h.prompts.switchRepository = true
        inner.switchBranch(Branch(name: "other", isRemote: false), drawnFor: h.dir.path("web"))
        try await drain { h.git.switching.arrivals == 1 && h.git.patience.arrivals == 1 }
        func end() async throws {
            h.git.switching.release(0)
            try await drain { !inner.isSwitchingBranch }
        }
        if arrival == .usedAfterwards {
            #expect(windows.close(h.projects))
            try await end()
        }
        let folder = try h.dir.folder("three"), file = try h.dir.file("three/c.txt", "main\n")
        if arrival == .calledBack {
            windows.becameKey(h.projects)
            #expect(h.projects.open(folder))
        } else {
            windows.openApart([folder])
        }
        let window = windows.current
        #expect((window === h.projects) == (arrival != .new))
        let tab = window.workspace.open(file)
        h.type("x", in: tab)
        if arrival == .usedAfterwards {
            #expect(!window.workspace.isSwitchingBranch)
            #expect(window.workspace.save(tab))
        } else {
            // One switch at a time, whoever asks
            #expect(window.workspace.isSwitchingBranch)
            #expect(!window.workspace.save(tab))
            #expect(try h.dir.read("three/c.txt") == "main\n")
            // It has taken long: asked once, about all that waits
            h.git.patience.release(0)
            try await drain { h.prompts.askedToSaveDuringSwitch == ["other"] }
            try await end()
        }
        #expect(!window.workspace.isSwitchingBranch)
        #expect(try h.dir.read("three/c.txt") == "xmain\n" && !tab.isDirty)
    }

    @Test func unsavedEditsInAnotherWindowKeepTheBranch() async throws {
        let repository = h.dir.path(".git").path
        h.repository.gitDirectory = repository
        #expect(h.projects.open(try h.dir.folder("inner")))
        let inner = h.projects.workspace
        #expect(windows.move(h.projects.front, to: nil))
        h.type("x", in: inner.open(try h.dir.file("inner/a.txt")))
        h.workspace.git.reload(root: h.dir.url)
        try await settle { h.workspace.git.topLevel != nil }
        h.workspace.switchBranch(Branch(name: "other", isRemote: false), drawnFor: h.dir.url)
        #expect(h.git.switched.isEmpty)
        #expect(h.prompts.problems == [.unsavedEditsInOtherProject(branch: "other", project: "inner")])
    }

    @Test func theSettingsReachTheViewersOfAllWindows() throws {
        let (window, _) = try apart()
        let viewers = RecordingViewers()
        window.viewers = viewers
        h.workspace.settings.previewScripts = .never
        #expect(h.viewers.permissionChanges == 1 && viewers.permissionChanges == 1)
    }
}

/// The windows that `WindowStage` makes, with the real editors. None of them comes on the screen here.
@MainActor
@Suite struct WindowStageTests {
    private let dir: TempDir, other: TempDir, scratch: ScratchDefaults, app: AppContext

    init() throws {
        dir = try TempDir()
        other = try TempDir()
        scratch = try ScratchDefaults()
        app = AppContext(arguments: [dir.url.path], defaults: scratch.defaults, settingsFile: nil, iconStore: nil, iconCache: nil)
        app.windows.presenter = nil
    }

    @MainActor private struct Shown {
        let context: WindowContext
        let window: NSWindow
        var text: CodeTextView { context.editor.textView }

        func until(_ condition: () -> Bool) async throws {
            try await settle {
                window.contentView?.layoutSubtreeIfNeeded()
                return condition()
            }
        }
        func types(into content: String) async throws {
            try await until { text.window === window && text.string == content && window.firstResponder === text }
        }
    }

    /// The window of a project, made here in place of the one of the scene as well
    private func shown(_ projects: Projects) -> Shown {
        let context = app.stage.context(of: projects)
        return Shown(context: context, window: app.stage.makeWindow(for: context))
    }

    private func second() throws -> Shown {
        app.windows.openApart([other.url])
        return shown(try #require(app.windows.list.last))
    }

    @Test func aWindowIsLikeTheOneOfTheScene() async throws {
        app.settings.appearance = .dark
        let second = try second(), context = second.context, window = second.window
        context.workspace.open(try other.file("b.txt", "bravo\n"))
        try await second.types(into: "bravo\n")
        #expect(context.window === window)
        #expect(window.title == "b.txt — " + other.url.lastPathComponent)
        #expect(window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        // The row of the tabs is part of the content, and lies under the window's own title bar
        #expect(window.contentView?.frame.size == window.frame.size)
        #expect(window.contentMinSize.width == Theme.Metrics.windowMinimum.width)
        // Its close button asks first, as in the scene's window
        #expect(window.delegate === context.closeGuard)
        // Which window the menus are about
        #expect(app.windows.current === context.projects)
        app.windows.becameKey(app.windows.first)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        #expect(app.windows.current === context.projects)
    }

    /// The system puts the window of the scene where that window was. It can have what was in another one now, and is
    /// where that one was before it is on the screen. In full screen the place is the one from before.
    @Test func theWindowOfTheSceneIsWhereItsProjectsWere() {
        func window(_ frame: CGRect) -> NSWindow {
            let window = NSWindow(contentRect: frame, styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            return window
        }
        // On the screen that the system takes for that of a window which is on none yet: with several of them, a place on
        // another one is kept as if it were on this one
        let screen = NSScreen.main?.visibleFrame.origin ?? .zero
        let last = window(CGRect(x: screen.x + 120, y: screen.y + 90, width: 800, height: 500))
        let scene = window(CGRect(x: screen.x + 40, y: screen.y + 40, width: 700, height: 450))
        let first = app.windows.first, context = app.stage.context(of: first)
        first.savedFrame = last.frameDescriptor
        context.attach(to: scene)
        #expect(scene.frame == last.frame)
        let place = CGPoint(x: screen.x + 60, y: screen.y + 70)
        scene.setFrameOrigin(place)
        context.attach(to: scene) // as whenever the views come into it again
        #expect(scene.frame.origin == place)
        NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: scene)
        #expect(first.savedFrame == scene.frameDescriptor)
    }

    /// The text goes from the editor of one window to that of the other, and back
    @Test func aTextIsInTheEditorOfItsWindow() async throws {
        let first = shown(app.windows.first), second = try second()
        app.windows.first.workspace.open(try dir.file("a.txt", "alpha\n"))
        second.context.workspace.open(try other.file("b.txt", "bravo\n"))
        try await first.types(into: "alpha\n")
        try await second.types(into: "bravo\n")
        let project = second.context.projects.front, document = try #require(project.workspace?.activeTab?.document)
        second.text.insertText("x", replacementRange: NSRange(location: 0, length: 0))

        #expect(app.windows.move(project, to: app.windows.first))
        // At once, before the views have come round to it
        #expect(second.text.string.isEmpty)
        #expect(first.text.string == "xbravo\n")
        try await first.types(into: "xbravo\n")
        first.text.insertText("y", replacementRange: NSRange(location: 0, length: 0))
        #expect(document.storage.string == "yxbravo\n")
        // What was typed in the other window can be undone here as well
        while document.undoManager.canUndo { document.undoManager.undo() }
        #expect(document.storage.string == "bravo\n")
        while document.undoManager.canRedo { document.undoManager.redo() }
        #expect(document.storage.string == "yxbravo\n")
        try await first.until { project.workspace?.treeEdit.scroller != nil }

        // Back to a window of its own, and to this one once more: the text it had before is shown again
        #expect(app.windows.move(project, to: nil))
        let third = shown(app.windows.current), text = document.storage.string
        try await third.types(into: text)
        try await first.types(into: "alpha\n")
        #expect(app.windows.move(project, to: app.windows.first))
        try await first.types(into: text)
        #expect(project.workspace?.treeEdit.scroller != nil)
    }

    /// Two projects leave before the views have come round to the first: the editor they leave shows neither, and
    /// their texts are in one editor each
    @Test func theEditorDoesNotTakeBackATextThatHasLeft() async throws {
        let third = try TempDir(), first = shown(app.windows.first), projects = app.windows.first
        projects.workspace.open(try dir.file("a.txt", "alpha\n"))
        let a = try #require(projects.workspace.activeTab?.document)
        #expect(projects.open(other.url))
        projects.workspace.open(try other.file("b.txt", "bravo\n"))
        #expect(projects.open(third.url))
        #expect(projects.show(projects.list[0]))
        try await first.types(into: "alpha\n")

        app.windows.openApart([dir.url, other.url])
        #expect(app.windows.list.count == 3 && projects.workspace.rootURL == third.url)
        let second = shown(app.windows.list[1])
        try await second.types(into: "alpha\n")
        try await first.until { first.text.window == nil }
        #expect(first.text.string.isEmpty)
        #expect(a.storage.layoutManagers.count == 1)
    }

    /// Nothing of a window that was closed is left behind
    @Test func aClosedWindowIsGone() async throws {
        weak var window: NSWindow?
        weak var context: WindowContext?
        weak var workspace: Workspace?
        do {
            let second = try second()
            (window, context, workspace) = (second.window, second.context, second.context.workspace)
            second.context.workspace.open(try other.file("b.txt", "bravo\n"))
            try await second.types(into: "bravo\n")
            #expect(app.windows.close(second.context.projects))
            app.stage.dismiss(second.context.projects)
        }
        try await settle { window == nil && context == nil && workspace == nil }
        #expect(app.windows.list.count == 1)
    }

    /// The system puts the window's buttons back to its own place whenever it lays out the title bar
    @Test func theButtonsStayInTheMiddleOfTheFirstRow() throws {
        let window = app.stage.makeWindow(for: app.stage.context(of: app.windows.first))
        let kinds = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
        let buttons = try kinds.map { try #require(window.standardWindowButton($0)) }
        let step = buttons[1].frame.minX - buttons[0].frame.minX
        WindowButtons.place(in: window)
        WindowButtons.place(in: window) // once is enough
        #expect(buttons[0].superview?.subviews.count { $0 is WindowButtons } == 1)
        func check(_ change: String) {
            window.layoutIfNeeded()
            for (index, button) in buttons.enumerated() {
                let place = button.convert(button.bounds, to: nil)
                #expect(window.frame.height - place.midY == Theme.Metrics.titleBarHeight / 2, "\(change), \(index)")
                #expect(place.minX == Theme.Metrics.windowButtonsLeading + CGFloat(index) * step, "\(change), \(index)")
                // All of it can be clicked
                for y in [place.minY + 1, place.maxY - 1] {
                    #expect(window.contentView?.superview?.hitTest(CGPoint(x: place.midX, y: y)) === button, "\(change), \(index)")
                }
            }
        }
        check("placed")
        for width in [900, 700, 1200] as [CGFloat] {
            window.setContentSize(CGSize(width: width, height: width / 2 + 200))
            check("resized")
        }
        window.title = "Another title"
        check("title")
        window.isDocumentEdited = true
        check("edited")
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView?.superview?.needsLayout = true
        check("appearance")
    }

    /// Where a drag in the title bar moves the window is worked out by AppKit and handed to the window server, which
    /// then moves it without asking the app: a tab there gets nothing of the drag. Events that a test sends to the
    /// window do not go that way, so AppKit is asked for the place itself. There is no public way to do that.
    @Test func aDragOfAProjectsTabIsNotOneOfTheWindow() async throws {
        let projects = app.windows.first, window = shown(projects).window, width: CGFloat = 1000
        window.setContentSize(CGSize(width: width, height: 600))
        let frame = NSSelectorFromString("_draggableFrame"), region = NSSelectorFromString("_regionForOpaqueViewsBlockingDraggableFrame:")
        try #require(window.responds(to: frame) && window.responds(to: region))
        let contains = try #require(dlsym(dlopen(nil, RTLD_NOW), "CGSPointInRegion"))
        /// Whether a drag from there is left to the app
        func isKept(_ x: CGFloat) -> Bool {
            typealias Frame = @convention(c) (NSWindow, Selector) -> CGRect
            typealias Region = @convention(c) (NSWindow, Selector, CGRect) -> OpaquePointer?
            typealias Contains = @convention(c) (OpaquePointer?, UnsafePointer<CGPoint>) -> Bool
            let all = unsafeBitCast(window.method(for: frame), to: Frame.self)(window, frame)
            var point = CGPoint(x: x, y: window.frame.height - Theme.Metrics.titleBarHeight / 2)
            return unsafeBitCast(contains, to: Contains.self)(
                unsafeBitCast(window.method(for: region), to: Region.self)(window, region, all), &point)
        }
        let button = Theme.Metrics.titleBarItemHeight + Theme.Metrics.titleBarSpacing
        let free = width - Theme.Metrics.titleBarTrailing - Theme.Metrics.commandCenterWidth - Theme.Metrics.titleBarFree
        let row = stride(from: Theme.Metrics.windowButtonsWidth + button + 5, to: free - button, by: 20)
        /// Whether a click there does something in a window that is not in front
        func takesFirstClick(_ x: CGFloat) throws -> Bool {
            let point = CGPoint(x: x, y: window.frame.height - Theme.Metrics.titleBarHeight / 2)
            let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            let press = try #require(event)
            return try #require(window.contentView?.superview?.hitTest(point)).acceptsFirstMouse(for: press)
        }
        func check(_ count: Int) async throws {
            try await settle {
                window.layoutIfNeeded()
                return row.allSatisfy(isKept)
            }
            #expect(projects.tabs.count == count)
            // The window is moved by what is free in the row
            #expect(!isKept(free + Theme.Metrics.titleBarFree / 2))
            // Behind another window as well: what does not take the click that brings it to the front leaves a drag that
            // begins with it to the system
            let refusing = try row.filter { try !takesFirstClick($0) }
            #expect(refusing.isEmpty, "with \(count)")
        }
        // The same place for any number: one that changes is not always handed on
        try await check(1)
        let third = try TempDir()
        projects.open(other.url)
        projects.open(third.url)
        try await check(3)
        projects.tabs.dropFirst().forEach { projects.close($0) }
        try await check(1)
        // But for the button that closes the project, which shows while there are unsaved edits: that click only brings
        // the window to the front
        let tab = projects.workspace.open(try dir.file("a.txt", "a\n"))
        tab.document?.storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "x")
        let places = Array(stride(from: Theme.Metrics.windowButtonsWidth + button, to: free - button, by: 2))
        var refusing: [CGFloat] = []
        try await settle {
            window.layoutIfNeeded()
            refusing = places.filter { (try? takesFirstClick($0)) == false }
            return !refusing.isEmpty
        }
        // The button is 16 points wide
        #expect(try #require(refusing.last) - refusing[0] <= 16 && refusing.count >= 7, "\(refusing)")
    }

    /// The window's buttons are not there in full screen, and what is beside them moves to the edge
    @Test func theRowBeginsAtTheEdgeInFullScreen() async throws {
        let first = shown(app.windows.first)
        try await first.until { first.context.window === first.window }
        #expect(first.context.hasButtons)
        NotificationCenter.default.post(name: NSWindow.didEnterFullScreenNotification, object: first.window)
        #expect(!first.context.hasButtons)
        NotificationCenter.default.post(name: NSWindow.willExitFullScreenNotification, object: first.window)
        #expect(first.context.hasButtons)
        // The system can fail to take it out of full screen, and tells the delegate alone
        first.window.delegate?.windowDidFailToExitFullScreen?(first.window)
        #expect(first.context.isFullScreen && !first.context.hasButtons)
        endFullScreen(first.window)
    }

    /// From when a window begins to leave full screen until it has left it, AppKit throws away the clicks of the whole
    /// app: those of other tests, too. So whoever says the first has to say the second, before anything else runs.
    private func endFullScreen(_ window: NSWindow) {
        NotificationCenter.default.post(name: NSWindow.didExitFullScreenNotification, object: window)
    }

    private func window(_ frame: CGRect) -> NSWindow {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    /// The first window was closed, and could not leave full screen for that: it is still on the screen, and one of the
    /// app's windows, though another has the keyboard
    @Test func aWindowThatStaysInFullScreenIsStillOneOfThem() throws {
        final class Quiet: NSWindow {
            var toggles = 0
            var isShown = true
            override var isVisible: Bool { isShown }
            override func toggleFullScreen(_ sender: Any?) { toggles += 1 }
        }
        let first = app.windows.first, context = app.stage.context(of: first)
        let window = Quiet(contentRect: CGRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        context.attach(to: window)
        let second = try second().context.projects
        app.windows.becameKey(second)
        NotificationCenter.default.post(name: NSWindow.didEnterFullScreenNotification, object: window)
        #expect(app.windows.close(first))
        app.stage.dismiss(first)
        #expect(window.toggles == 1 && app.windows.list.count == 1)
        NotificationCenter.default.post(name: NSWindow.willExitFullScreenNotification, object: window)
        window.delegate?.windowDidFailToExitFullScreen?(window)
        #expect(app.windows.list.map(ObjectIdentifier.init) == [first, second].map(ObjectIdentifier.init))
        #expect(app.windows.current === second && context.isFullScreen)

        // Closed when it was on its way out already, it is out of sight at once, whatever the system says then
        NotificationCenter.default.post(name: NSWindow.willExitFullScreenNotification, object: window)
        #expect(app.windows.close(first))
        app.stage.dismiss(first)
        window.isShown = false
        window.delegate?.windowDidFailToExitFullScreen?(window)
        #expect(window.toggles == 1 && app.windows.list.count == 1)
        endFullScreen(window)
    }

    /// The strip that has the buttons in full screen lies over the tabs: what is clicked beside the buttons is a tab
    @Test func clicksInTheStripReachTheWindowBelow() throws {
        let below = window(CGRect(x: 100, y: 100, width: 800, height: 500)), strip = window(CGRect(x: 100, y: 568, width: 800, height: 32))
        let view = PassingView(to: below)
        strip.contentView = view
        var passed: [NSEvent] = []
        view.send = { passed.append($0) }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .rightMouseDragged] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: 300, y: 10), modifierFlags: .option, timestamp: 1,
                                                        windowNumber: strip.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            switch type {
            case .leftMouseDown: view.mouseDown(with: event)
            case .leftMouseDragged: view.mouseDragged(with: event)
            case .leftMouseUp: view.mouseUp(with: event)
            case .rightMouseDown: view.rightMouseDown(with: event)
            default: view.rightMouseDragged(with: event)
            }
        }
        #expect(passed.map(\.type) == [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .rightMouseDragged])
        for event in passed {
            #expect(event.windowNumber == below.windowNumber && event.locationInWindow == CGPoint(x: 300, y: 478))
            #expect(event.modifierFlags.contains(.option) && event.clickCount == 1)
        }
    }

    /// With more projects than there is room for, the row is scrolled by what arrives in the strip over it. SwiftUI's
    /// scroll view is one of AppKit, with views in it that keep what they get to themselves.
    @Test func theRowIsScrolledThroughTheStrip() throws {
        final class Row: NSScrollView {
            var events: [NSEvent] = []
            override func scrollWheel(with event: NSEvent) { events.append(event) }
        }
        final class Tabs: NSView {
            override func scrollWheel(with event: NSEvent) {}
        }
        let below = window(CGRect(x: 100, y: 100, width: 800, height: 32)), strip = window(below.frame)
        let row = Row(frame: CGRect(x: 200, y: 0, width: 400, height: 32)), view = PassingView(to: below)
        row.documentView = Tabs(frame: CGRect(x: 0, y: 0, width: 2000, height: 32))
        below.contentView?.addSubview(row)
        strip.contentView = view
        func scroll(at x: CGFloat, _ phase: CGScrollPhase? = nil, momentum: CGMomentumScrollPhase = .none) throws {
            guard let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: -50, wheel3: 0) else {
                Issue.record("no event")
                return
            }
            if phase != nil || momentum != .none {
                wheel.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                wheel.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase?.rawValue ?? 0))
                wheel.setIntegerValueField(.scrollWheelEventMomentumPhase, value: Int64(momentum.rawValue))
            }
            // The event has no window, so its place is one of the screen, from the top: it is read as one in the strip
            wheel.location = CGPoint(x: x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - 16)
            view.scrollWheel(with: try #require(NSEvent(cgEvent: wheel)))
        }
        try scroll(at: 100) // beside the tabs
        #expect(row.events.isEmpty)
        try scroll(at: 300)
        #expect(row.events.map(\.scrollingDeltaX) == [-50])
        // Fingers on the trackpad: what they began goes on where it began, wherever the pointer is by then, and so
        // does what comes after they were lifted
        row.events = []
        try scroll(at: 300, .began)
        try scroll(at: 100, .changed)
        try scroll(at: 100, .ended)
        try scroll(at: 100, momentum: .begin)
        try scroll(at: 100, momentum: .end)
        #expect(row.events.count == 5)
        try scroll(at: 100, .began)
        try scroll(at: 300, .changed)
        try scroll(at: 100)
        #expect(row.events.count == 5)
    }

    @Test func aWindowThatIsDroppedFitsOnTheScreen() {
        let screen = CGRect(x: 100, y: 50, width: 1000, height: 800)
        func fit(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat = 400, _ height: CGFloat = 300) -> CGRect {
            WindowStage.fit(CGRect(x: x, y: y, width: width, height: height), into: screen)
        }
        #expect(fit(300, 200) == CGRect(x: 300, y: 200, width: 400, height: 300))
        #expect(fit(0, 0).origin == CGPoint(x: 100, y: 50))
        #expect(fit(1000, 800).origin == CGPoint(x: 700, y: 550))
        // Too large for it: the title bar and the buttons can be reached
        #expect(fit(0, 0, 1200, 900) == CGRect(x: 100, y: -50, width: 1200, height: 900))
    }
}
