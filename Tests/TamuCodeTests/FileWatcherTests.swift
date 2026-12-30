import AppKit
import Testing
import TamuCore
@testable import TamuCode

@MainActor
@Suite struct FileWatcherTests {
    private final class Events {
        var all: [FileWatcher.Event] = []
        var count = 0
    }

    private func writeInPlace(_ text: String, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data(text.utf8))
    }

    @Test func folderWatcherReportsChangedFiles() async throws {
        let dir = try TempDir()
        let events = Events()
        let watcher = FileWatcher(paths: [dir.url.path]) { events.all += $0 }
        defer { watcher.stop() }
        let file = dir.path("sub/a.txt")
        // The stream starts asynchronously, so keep writing until an event for the file arrives
        var round = 0
        try await settle {
            round += 1
            _ = try? dir.file("sub/a.txt", "round \(round)")
            return events.all.contains { $0.path == file.path }
        }
    }

    /// A replacement leaves the watched file dead: the watcher has to follow the path to the new file
    @Test func everyReplacementIsReported() async throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "one")
        let events = Events()
        let watcher = SingleFileWatcher(path: url.path) { events.count += 1 }
        defer { watcher.stop() }
        for i in 1...3 {
            let seen = events.count
            try Data("replace \(i)".utf8).write(to: url, options: .atomic)
            try await settle { events.count > seen }
        }
        let seen = events.count
        try writeInPlace("in place", to: url)
        try await settle { events.count > seen }
    }

    /// The app's own save is a replacement too. Outside changes still arrive afterwards.
    @Test func outsideChangeAfterTheDocumentWasSavedIsReported() async throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "one\n")
        var access = FileAccess()
        let document = Document(location: access.open(url), environment: .quiet)
        let events = Events()
        let watcher = SingleFileWatcher(path: url.path) { events.count += 1 }
        defer { watcher.stop() }
        document.storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "x")
        try document.save()
        try await settle { events.count > 0 }
        let seen = events.count
        try writeInPlace("outside\n", to: url)
        try await settle { events.count > seen }
        document.checkDisk()
        #expect(document.storage.string == "outside\n")
    }

    /// A file that was deleted and created again is watched again after `refresh` (called when the app comes to the front)
    @Test func recreatedFileIsWatchedAgainAfterRefresh() async throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "one")
        let events = Events()
        let watcher = SingleFileWatcher(path: url.path) { events.count += 1 }
        defer { watcher.stop() }
        try FileManager.default.removeItem(at: url)
        try await settle { events.count > 0 }
        try Data("again".utf8).write(to: url)
        watcher.refresh()
        let seen = events.count
        try writeInPlace("changed", to: url)
        try await settle { events.count > seen }
    }

    @Test func ownWatcherIsNeededByRealPath() throws {
        let dir = try TempDir()
        let root = try dir.folder("ws")
        let inside = try dir.file("ws/in.txt")
        let outside = try dir.file("out/real.txt")
        let linkOut = try dir.link("ws/link.txt", to: "../out/real.txt")
        let linkIn = try dir.link("ws/inlink.txt", to: "in.txt")
        #expect(!SingleFileWatcher.isNeeded(for: inside, root: root))
        #expect(SingleFileWatcher.isNeeded(for: outside, root: root))
        #expect(SingleFileWatcher.isNeeded(for: linkOut, root: root))
        #expect(!SingleFileWatcher.isNeeded(for: linkIn, root: root))
        #expect(SingleFileWatcher.isNeeded(for: inside, root: nil))
        // A folder whose name merely starts like the root is outside
        #expect(SingleFileWatcher.isNeeded(for: try dir.file("ws2/x.txt"), root: root))
    }

    /// A key that keeps getting requests does not hold up another key, and its own wait is not extended
    @Test func busyKeyDoesNotDelayAnotherKey() async throws {
        let gate = Gate<Void>()
        let throttle = KeyedThrottle<String>(delay: .milliseconds(200)) { _ in await gate.wait() }
        var a = 0, b = 0
        throttle.schedule("b") { b += 1 }
        for _ in 0..<5 { throttle.schedule("a") { a += 1 } }
        // One wait per key, however many requests the key gets
        try await drain { gate.arrivals == 2 }
        await drain()
        #expect(gate.arrivals == 2)
        // When b's wait ends, b is handled although requests for a keep coming
        gate.release(0)
        try await drain { b == 1 }
        #expect(a == 0)
        for _ in 0..<3 { throttle.schedule("a") { a += 1 } }
        await drain()
        #expect(gate.arrivals == 2)
        gate.release(1)
        try await drain { a == 1 }
        // A key that was handled waits again on its next request
        throttle.schedule("a") { a += 1 }
        try await drain { gate.arrivals == 3 }
        gate.release(2)
        try await drain { a == 2 }
        #expect(b == 1)
    }
}

@Suite struct FileChangesTests {
    private let root = "/w/project"
    private let git = "/w/project/.git"

    private func changes(_ events: FileWatcher.Event...) -> FileChanges {
        FileChanges(events, root: root, gitDirectory: git)
    }

    @Test func changedFileMarksItsFolderAndItself() {
        let result = changes(.init(path: "/w/project/src/a.swift"))
        #expect(!result.gitChanged)
        #expect(result.folders == ["/w/project/src/a.swift", "/w/project/src"])
        #expect(result.rescan.isEmpty)
        #expect(result.touchesWorkTree)
    }

    @Test func gitDirectoryChangesRefreshGitOnly() {
        let result = changes(.init(path: "/w/project/.git/HEAD"), .init(path: "/w/project/.git/refs/heads/main"))
        #expect(result.gitChanged)
        #expect(!result.touchesWorkTree)
    }

    /// Objects and lock files change during every git command without changing what is shown
    @Test func objectAndLockFilesAreNotAGitChange() {
        let result = changes(.init(path: "/w/project/.git/objects/ab/cdef"), .init(path: "/w/project/.git/index.lock"))
        #expect(!result.gitChanged)
        #expect(!result.touchesWorkTree)
        #expect(changes(.init(path: "/w/project/.git/objects", recursive: true)).gitChanged)
    }

    /// git gives the shared part of a split index a new date whenever it is read: the app's own reads do
    /// that, and each would bring the next. What is staged is written to the index itself.
    @Test func aSharedIndexThatWasReadIsNotAGitChange() {
        #expect(!changes(.init(path: "/w/project/.git/sharedindex.0123456789abcdef")).gitChanged)
        #expect(changes(.init(path: "/w/project/.git/index")).gitChanged)
    }

    /// Only what lies inside the git directory tells what kind of file changed, not the folders above it
    @Test func aRepositoryBelowAFolderNamedObjectsIsFollowed() {
        func changes(_ path: String) -> FileChanges {
            FileChanges([.init(path: path)], root: "/w/objects/repo", gitDirectory: "/w/objects/repo/.git")
        }
        #expect(changes("/w/objects/repo/.git/HEAD").gitChanged)
        #expect(changes("/w/objects/repo/.git/refs/heads/main").gitChanged)
        #expect(!changes("/w/objects/repo/.git/objects/ab/cdef").gitChanged)
    }

    @Test func recursiveEventRescansItsSubtree() {
        let result = changes(.init(path: "/w/project/src", recursive: true))
        #expect(result.rescan == ["/w/project/src"])
        #expect(!result.gitChanged)
        // The whole folder changed, git directory included
        let whole = changes(.init(path: "/w/project", recursive: true))
        #expect(whole.rescan == ["/w/project"])
        #expect(whole.gitChanged)
    }

    /// The path of a dropped-events notice cannot be trusted: everything is read again
    @Test func recursiveEventOutsideTheRootRescansEverything() {
        let result = changes(.init(path: "/", recursive: true))
        #expect(result.rescan == ["/w/project"])
        #expect(result.gitChanged)
        let plain = FileChanges([.init(path: "/", recursive: true)], root: root, gitDirectory: nil)
        #expect(!plain.gitChanged)
    }

    /// The events name a folder as the disk does, the root and the git directory come from `URL`: the same
    /// letter can be written differently in the two
    @Test func theFoldersAreRecognizedHoweverTheirNamesAreWritten() {
        let composed = "/w/プロジェクト", apart = composed.decomposedStringWithCanonicalMapping
        for (event, root) in [(composed, apart), (apart, composed)] {
            let commit = FileChanges([.init(path: event + "/.git/HEAD")], root: root, gitDirectory: root + "/.git")
            #expect(commit.gitChanged)
            #expect(!commit.touchesWorkTree)
            #expect(!FileChanges([.init(path: event + "/.git/index.lock")], root: root, gitDirectory: root + "/.git").gitChanged)
            let dropped = FileChanges([.init(path: event + "/src", recursive: true)], root: root, gitDirectory: root + "/.git")
            #expect(dropped.rescan == [event + "/src"])
            #expect(!dropped.gitChanged)
        }
    }

    @Test func gitDirectoryOutsideTheRootIsRecognized() {
        let result = FileChanges([.init(path: "/w/repo/.git/HEAD")], root: "/w/repo/sub", gitDirectory: "/w/repo/.git")
        #expect(result.gitChanged)
        #expect(!result.touchesWorkTree)
    }
}
