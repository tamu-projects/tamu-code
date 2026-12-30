import Foundation
import Testing
import TamuCore
@testable import TamuCode

@MainActor
@Suite struct PaletteViewTests {
    /// The palette draws a fixed number of rows; the selected one has to be among them wherever it is
    @Test func theDrawnRowsAlwaysIncludeTheSelectedOne() {
        #expect(PaletteView.window(count: 0, selection: 0, limit: 12) == 0..<0)
        #expect(PaletteView.window(count: 5, selection: 4, limit: 12) == 0..<5)
        #expect(PaletteView.window(count: 60, selection: 0, limit: 12) == 0..<12)
        #expect(PaletteView.window(count: 60, selection: 59, limit: 12) == 48..<60)
        for selection in 0..<60 {
            let shown = PaletteView.window(count: 60, selection: selection, limit: 12)
            #expect(shown.contains(selection) && shown.count == 12)
        }
    }
}

@Suite struct PaletteStateTests {
    private let folder = URL(fileURLWithPath: "/w/a")
    private let other = URL(fileURLWithPath: "/w/b")
    private func file(_ path: String) -> PaletteItem { .file(path: path, positions: []) }

    /// Searches for a changed query and lets its result arrive at once
    private func show(_ items: [PaletteItem], in state: inout PaletteState, root: URL) {
        let ticket = state.queryChanged(root: root)
        _ = state.deliver(items, for: ticket)
    }

    @Test func resultOfAnOlderSearchIsDropped() {
        var state = PaletteState()
        let first = state.queryChanged(root: folder)
        let second = state.queryChanged(root: folder)
        let newer = state.deliver([file("second")], for: second)
        let older = state.deliver([file("first")], for: first)
        #expect(newer)
        #expect(!older)
        #expect(state.items == [file("second")])
    }

    /// Between a change of the query and its first result, the rows on screen were found for the previous query
    @Test func rowsAreNotActedOnUntilTheResultForTheCurrentQueryArrives() {
        var state = PaletteState()
        show([file("old")], in: &state, root: folder)
        #expect(state.item(at: 0, root: folder) == file("old"))
        let ticket = state.queryChanged(root: folder)
        #expect(state.items == [file("old")]) // still on screen
        #expect(state.item(at: 0, root: folder) == nil)
        #expect(!state.accepts(file("old"), drawnFor: folder, root: folder))
        _ = state.deliver([file("new")], for: ticket)
        #expect(state.item(at: 0, root: folder) == file("new"))
        #expect(state.item(at: 1, root: folder) == nil)
    }

    /// A rebuild of the file list starts a newer search for the same query. The rows on screen are still results
    /// for that query, so they keep working, and the older search's result is dropped all the same.
    @Test func rowsStayUsableWhileTheSameQueryIsSearchedAgain() {
        var state = PaletteState()
        let shown = state.queryChanged(root: folder)
        _ = state.deliver([file("a")], for: shown)
        let again = state.refresh(root: folder)
        #expect(state.item(at: 0, root: folder) == file("a"))
        #expect(state.accepts(file("a"), drawnFor: folder, root: folder))
        let late = state.deliver([file("late")], for: shown)
        let fresh = state.deliver([file("a"), file("b")], for: again)
        #expect(!late)
        #expect(fresh)
        #expect(state.items == [file("a"), file("b")])
    }

    @Test func switchingTheFolderDropsRowsAndPendingResults() {
        var state = PaletteState()
        show([file("a")], in: &state, root: folder)
        let pending = state.refresh(root: folder)
        state.rootChanged()
        #expect(state.items.isEmpty)
        #expect(state.itemsRoot == nil)
        let stale = state.deliver([file("a")], for: pending)
        #expect(!stale)
        #expect(state.item(at: 0, root: other) == nil)
    }

    /// A row drawn for the previous folder must not open the same relative path in the new one
    @Test func clickNeedsTheFolderTheRowWasDrawnFor() {
        var state = PaletteState()
        show([file("a")], in: &state, root: other)
        #expect(state.accepts(file("a"), drawnFor: other, root: other))
        #expect(!state.accepts(file("a"), drawnFor: folder, root: other))
        #expect(!state.accepts(file("gone"), drawnFor: other, root: other))
        // The rows are for a folder that is not open any more
        #expect(!state.accepts(file("a"), drawnFor: other, root: folder))
        #expect(state.item(at: 0, root: folder) == nil)
    }
}

/// The order in which builds and searches finish is decided by each test: nothing here waits for a clock.
@MainActor
@Suite struct PaletteModelTests {
    @MainActor private final class Host: PaletteHost {
        var rootURL: URL?
        var recentPaths: [String] = []
        var language = AppLanguage.en
        var opened: [String] = []
        var performed: [CommandID] = []
        var revealed: [[Int]] = []
        var dismissals = 0

        func paletteOpen(_ url: URL) { opened.append(url.path) }
        func perform(_ id: CommandID) { performed.append(id) }
        func paletteReveal(line: Int, column: Int) { revealed.append([line, column]) }
        func paletteDismissed() { dismissals += 1 }
    }

    @MainActor private final class Harness {
        let host = Host()
        let model = PaletteModel()
        let builds = Gate<FileIndex.Listing>()
        let matches = Gate<[PaletteItem]>()
        /// What each match was asked for, in the order the matches started
        var asked: [(query: String, files: [String])] = []

        static let folderA = URL(fileURLWithPath: "/w/a")
        static let folderB = URL(fileURLWithPath: "/w/b")

        init() {
            host.rootURL = Self.folderA
            model.host = host
            model.buildListing = { [self] _ in await builds.wait() }
            model.matchFiles = { [self] query, files in
                note(query, files)
                return await matches.wait()
            }
        }

        private func note(_ query: String, _ files: [String]) { asked.append((query, files)) }

        /// Opens Quick Open on a folder with these files and lets the first list arrive
        static func open(_ files: [String]) async throws -> Harness {
            let harness = Harness()
            harness.model.present(.files)
            try await drain { harness.builds.arrivals == 1 }
            #expect(harness.model.isIndexing)
            try await harness.finishBuild(0, files)
            #expect(!harness.model.isIndexing)
            return harness
        }

        /// Lets build number `index` finish with these files, and waits until its result was handled
        func finishBuild(_ index: Int, _ files: [String], truncated: Bool = false) async throws {
            try await drain { self.builds.arrivals > index }
            let handled = model.asyncFinished
            builds.release(index, FileIndex.Listing(files: files.sorted(), truncated: truncated))
            try await drain { self.model.asyncFinished == handled + 1 }
            // A search started by the new list has reached its gate
            try await drain { self.matches.arrivals + self.builds.arrivals == self.model.asyncStarted }
        }

        /// Lets match number `index` finish with what the real matcher finds, and waits until it was handled
        func finishMatch(_ index: Int) async throws {
            try await drain { self.matches.arrivals > index }
            let (query, files) = asked[index]
            let found = FuzzyMatcher.search(query, in: files, limit: PaletteModel.fileLimit)
                .map { PaletteItem.file(path: files[$0.index], positions: $0.positions) }
            let handled = model.asyncFinished
            matches.release(index, found)
            try await drain { self.model.asyncFinished == handled + 1 }
        }

        var isIdle: Bool { model.asyncStarted == model.asyncFinished }

        /// Types a query and waits until its search has started
        func type(_ query: String) async throws {
            let before = matches.arrivals
            model.query = query
            try await drain { self.matches.arrivals == before + 1 }
            // A rebuild started by this search has reached its gate as well
            try await drain { self.matches.arrivals + self.builds.arrivals == self.model.asyncStarted }
        }

        var paths: [String] {
            model.items.compactMap { if case .file(let path, _) = $0 { path } else { nil } }
        }
    }

    // MARK: - The three ordering rules

    @Test func resultOfAnOlderQueryIsDropped() async throws {
        let h = try await Harness.open(["a.txt", "ab.txt", "b.txt"])
        #expect(h.paths == ["a.txt", "ab.txt", "b.txt"])
        try await h.type("a")
        try await h.type("ab")
        try await h.finishMatch(1)
        #expect(h.paths == ["ab.txt"])
        try await h.finishMatch(0) // the older search finishes last
        #expect(h.paths == ["ab.txt"])
        #expect(h.isIdle)
    }

    /// Typing and pressing Return at once must not open a file found for the previous query
    @Test func returnDoesNothingUntilTheResultForTheCurrentQueryIsShown() async throws {
        let h = try await Harness.open(["a.txt", "ab.txt", "b.txt"])
        try await h.type("b")
        try await h.finishMatch(0)
        #expect(h.paths.first == "b.txt")
        try await h.type("a")
        h.model.accept()
        #expect(h.host.opened.isEmpty)
        #expect(h.model.isPresented)
        // Nothing is kept waiting: the result arriving later does not open anything by itself
        try await h.finishMatch(1)
        #expect(h.host.opened.isEmpty)
        h.model.accept()
        #expect(h.host.opened == ["/w/a/a.txt"])
        #expect(!h.model.isPresented)
        #expect(h.host.dismissals == 1)
    }

    /// While the list is rebuilt for an unchanged query a newer search is under way, but the rows on screen are
    /// results for that query: Return acts on them at once
    @Test func returnWorksWhileTheSameQueryIsSearchedAgain() async throws {
        let h = try await Harness.open(["a.txt", "ab.txt", "b.txt"])
        h.model.invalidateIndex()
        try await h.type("ab") // the list is stale: this search starts a rebuild
        #expect(h.builds.arrivals == 2)
        try await h.finishMatch(0)
        #expect(h.paths == ["ab.txt"])
        try await h.finishBuild(1, ["a.txt", "ab.txt", "abc.txt", "b.txt"])
        #expect(h.matches.arrivals == 2) // searching "ab" again on the new list
        h.model.accept()
        #expect(h.host.opened == ["/w/a/ab.txt"])
    }

    /// The file list keeps answering while files change, and a build that saw changes is still used
    @Test func changesDuringABuildDoNotKeepTheListFromArriving() async throws {
        let h = Harness()
        h.model.present(.files)
        try await drain { h.builds.arrivals == 1 }
        for _ in 0..<3 { h.model.invalidateIndex() }
        try await h.finishBuild(0, ["a.txt", "b.txt"])
        #expect(h.paths == ["a.txt", "b.txt"])
        #expect(!h.model.isIndexing)
        // The list may miss what changed meanwhile, so showing it starts one more build. The rows stay.
        #expect(h.builds.arrivals == 2)
        try await h.finishBuild(1, ["a.txt", "b.txt"])
        #expect(h.paths == ["a.txt", "b.txt"])
        #expect(h.builds.arrivals == 2) // the same list and no more changes: settled
        // A change notice alone starts no build; the next search on the stale list does
        h.model.invalidateIndex()
        await drain()
        #expect(h.builds.arrivals == 2)
        try await h.type("a")
        #expect(h.builds.arrivals == 3)
        try await h.finishMatch(0)
        #expect(h.paths == ["a.txt"])
        #expect(!h.model.isIndexing)
    }

    @Test func switchingTheFolderInvalidatesRowsSearchesAndBuilds() async throws {
        let h = try await Harness.open(["ab.txt", "old.txt"])
        try await h.type("ab")
        try await h.finishMatch(0)
        let drawn = try #require(h.model.items.first)
        let drawnRoot = h.model.itemsRoot
        #expect(drawnRoot == Harness.folderA)
        h.model.invalidateIndex()
        try await h.type("a") // a search and a rebuild for folder A are under way
        #expect(h.builds.arrivals == 2)

        h.host.rootURL = Harness.folderB
        h.model.rootChanged()
        #expect(h.model.items.isEmpty)
        h.model.accept()
        h.model.accept(drawn, drawnFor: drawnRoot)
        #expect(h.host.opened.isEmpty)

        // What was under way for folder A arrives and is not used
        try await h.finishMatch(1)
        #expect(h.model.items.isEmpty)
        try await h.finishBuild(1, ["ab.txt", "old.txt", "old2.txt"])
        #expect(h.model.items.isEmpty)
        #expect(h.model.isIndexing)
        #expect(h.builds.arrivals == 3) // the build for folder B starts once the old one is out of the way

        try await h.finishBuild(2, ["ab.txt", "new.txt"])
        #expect(h.asked.last?.files == ["ab.txt", "new.txt"])
        try await h.finishMatch(2)
        #expect(h.paths == ["ab.txt"])
        #expect(h.model.itemsRoot == Harness.folderB)
        // A row drawn for folder A must not open the same relative path in folder B
        h.model.accept(drawn, drawnFor: drawnRoot)
        #expect(h.host.opened.isEmpty)
        h.model.accept()
        #expect(h.host.opened == ["/w/b/ab.txt"])
    }

    // MARK: - Clicks and the selection

    /// A click opens the item that was clicked, wherever it is by now, not whatever is in that row
    @Test func clickOpensTheClickedItemNotItsRow() async throws {
        let h = try await Harness.open(["a.txt", "ab.txt", "b.txt"])
        let clicked = h.model.items[1]
        let root = h.model.itemsRoot
        #expect(clicked == .file(path: "ab.txt", positions: []))
        // The rows change between drawing and the click: a file appears above
        h.model.invalidateIndex()
        h.model.present(.files)
        try await h.finishBuild(1, ["0.txt", "a.txt", "ab.txt", "b.txt"])
        #expect(h.paths == ["0.txt", "a.txt", "ab.txt", "b.txt"])
        h.model.accept(clicked, drawnFor: root)
        #expect(h.host.opened == ["/w/a/ab.txt"])
    }

    @Test func clickOnARowThatIsGoneDoesNothing() async throws {
        let h = try await Harness.open(["a.txt", "b.txt"])
        let gone = h.model.items[1]
        let root = h.model.itemsRoot
        try await h.type("a")
        // Still on screen, but found for the previous query
        h.model.accept(gone, drawnFor: root)
        try await h.finishMatch(0)
        h.model.accept(gone, drawnFor: root)
        #expect(h.host.opened.isEmpty)
        #expect(h.model.isPresented)
    }

    /// A rebuild that ends with the same list leaves the rows alone; showing them again would move the selection
    @Test func rebuildWithTheSameListKeepsTheSelection() async throws {
        let files = ["a.txt", "ab.txt", "b.txt"]
        let h = try await Harness.open(files)
        h.model.invalidateIndex()
        try await h.type("a")
        try await h.finishMatch(0)
        h.model.moveSelection(1)
        #expect(h.model.selection == 1)
        try await h.finishBuild(1, files)
        #expect(h.matches.arrivals == 1) // no new search
        #expect(h.model.selection == 1)
        h.model.accept()
        #expect(h.host.opened == ["/w/a/ab.txt"])
    }

    @Test func newRowsStartAtTheTop() async throws {
        let h = try await Harness.open(["a.txt", "ab.txt", "b.txt"])
        h.model.moveSelection(-1)
        #expect(h.model.selection == 2)
        try await h.type("a")
        try await h.finishMatch(0)
        #expect(h.model.selection == 0)
    }

    /// A search that comes during a build which does not cover the latest change books another build
    @Test func searchDuringAnOutdatedBuildBooksARebuild() async throws {
        let files = ["a.txt", "b.txt"]
        let h = try await Harness.open(files)
        h.model.invalidateIndex()
        try await h.type("a") // starts build 1
        h.model.invalidateIndex() // build 1 does not cover this
        try await h.type("b")
        #expect(h.builds.arrivals == 2)
        try await h.finishBuild(1, files)
        #expect(h.builds.arrivals == 3)
        try await h.finishBuild(2, files)
        #expect(h.builds.arrivals == 3) // settled
    }

    // MARK: - The other modes

    @Test func emptyQueryShowsRecentFilesFirst() async throws {
        let h = Harness()
        h.host.recentPaths = ["b.txt", "gone.txt"]
        h.model.present(.files)
        try await drain { h.builds.arrivals == 1 }
        try await h.finishBuild(0, ["a.txt", "b.txt", "c.txt"])
        #expect(h.paths == ["b.txt", "a.txt", "c.txt"])
    }

    @Test func truncatedListIsReported() async throws {
        let h = Harness()
        h.model.present(.files)
        try await drain { h.builds.arrivals == 1 }
        try await h.finishBuild(0, ["a.txt"], truncated: true)
        #expect(h.model.isTruncated)
    }

    @Test func commandModeRunsACommand() async throws {
        let h = Harness()
        h.model.present(.commands)
        #expect(h.model.mode == .commands)
        #expect(!h.model.items.contains(.command(.commandPalette)))
        h.model.query = ">save all"
        #expect(h.model.items.first == .command(.saveAll))
        h.model.accept()
        #expect(h.host.performed == [.saveAll])
        #expect(!h.model.isPresented)
        #expect(h.builds.arrivals == 0) // the file list is not built for commands
    }

    @Test func goToLineRevealsLineAndColumn() async throws {
        let h = Harness()
        h.model.present(.goToLine)
        h.model.query = ":12:5"
        h.model.accept()
        #expect(h.host.revealed == [[12, 4]])
        h.model.present(.goToLine)
        h.model.query = ":x"
        h.model.accept()
        h.model.query = ":7"
        h.model.accept()
        #expect(h.host.revealed == [[12, 4], [7, 0]])
        // The largest and the smallest number that can be typed
        h.model.present(.goToLine)
        h.model.query = ":-9223372036854775808:-9223372036854775808"
        h.model.accept()
        h.model.present(.goToLine)
        h.model.query = ":9223372036854775807:9223372036854775807"
        h.model.accept()
        #expect(h.host.revealed.suffix(2) == [[Int.min, 0], [Int.max, Int.max - 1]])
    }

    @Test func withoutAFolderThereIsNothingToOpen() async throws {
        let h = Harness()
        h.host.rootURL = nil
        h.model.present(.files)
        h.model.query = "a"
        h.model.accept()
        #expect(h.model.items.isEmpty)
        #expect(h.builds.arrivals == 0)
        #expect(h.host.opened.isEmpty)
    }
}
