import Foundation
import Testing
import TamuCore

@Suite struct SessionTests {
    @Test func savesAndLoads() throws {
        let scratch = try ScratchDefaults()
        let store = SessionStore(defaults: scratch.defaults)
        #expect(store.load() == nil)
        var session = Session()
        session.rootPath = "/w/project"
        session.openFiles = ["/w/project/a.swift", "/w/project/b.swift"]
        session.activeFile = "/w/project/b.swift"
        session.panel = "search"
        session.sidebarVisible = false
        session.selections = ["/w/project/a.swift": 12]
        session.recentFiles = ["b.swift", "a.swift"]
        var other = Session()
        other.rootPath = "/w/other"
        let sessions = ProjectSessions(projects: [other, session], front: 1)
        store.save(sessions)
        #expect(store.load() == sessions)
    }

    /// Before a window had several projects there was one session, under another key. It comes back as the only
    /// project, and from the first save on there is one place where sessions are kept.
    @Test func theSessionFromBeforeThereWereSeveralIsTakenOver() throws {
        let scratch = try ScratchDefaults()
        let store = SessionStore(defaults: scratch.defaults)
        scratch.defaults.set(Data(#"{"rootPath":"/w/project","openFiles":["/w/project/a.swift"]}"#.utf8), forKey: "session")
        let sessions = try #require(store.load())
        #expect(sessions.projects.map(\.rootPath) == ["/w/project"])
        #expect(sessions.projects[0].openFiles == ["/w/project/a.swift"])
        #expect(sessions.front == 0)
        #expect(scratch.defaults.data(forKey: "session") != nil) // reading takes nothing away
        store.save(sessions)
        #expect(scratch.defaults.data(forKey: "session") == nil)
        #expect(store.load() == sessions)
    }

    /// One project that cannot be read does not take the others with it, and the one in front stays in front
    @Test func aProjectThatCannotBeReadIsLeftOut() throws {
        func front(_ front: Int) throws -> (paths: [String?], front: Int) {
            let json = #"{"projects":[{"rootPath":"/a"},{"rootPath":7},{"rootPath":"/b"},{"rootPath":"/c"}],"front":\#(front)}"#
            let sessions = try JSONDecoder().decode(ProjectSessions.self, from: Data(json.utf8))
            return (sessions.projects.map(\.rootPath), sessions.front)
        }
        #expect(try front(0) == (["/a", "/b", "/c"], 0))
        #expect(try front(3) == (["/a", "/b", "/c"], 2))
        #expect(try front(1).front == 1) // the unreadable one was in front: the next takes its place
        #expect(try front(-1).front == 0)
    }

    /// The windows beside the first are kept in its session. One that cannot be read is left out as well, and what
    /// was written while there was one window only is read as before.
    @Test func theOtherWindowsAreKeptWithTheFirst() throws {
        let scratch = try ScratchDefaults()
        let store = SessionStore(defaults: scratch.defaults)
        var session = Session()
        session.rootPath = "/w/project"
        let other = ProjectSessions(projects: [session], front: 0, frame: "10 20 900 600 0 0 1512 948 ")
        let sessions = ProjectSessions(projects: [], front: 0, others: [other, other])
        store.save(sessions)
        #expect(store.load() == sessions)

        func read(_ json: String) throws -> ProjectSessions {
            try JSONDecoder().decode(ProjectSessions.self, from: Data(json.utf8))
        }
        let windows = try read(#"{"projects":[],"front":0,"others":[{"front":0},{"projects":[{"rootPath":"/b"}],"frame":5}]}"#)
        #expect(windows.others?.map { $0.projects.map(\.rootPath) } == [["/b"]])
        #expect(windows.others?[0].frame == nil)
        #expect(try read(#"{"projects":[{"rootPath":"/a"}],"front":0}"#).others == nil)
        // The record of the first window is the one the others are in
        for broken in [#""projects":[{"rootPath":"/a"}],"front":"0""#, #""projects":7,"front":0"#, #""front":0"#] {
            #expect(try read("{\(broken),\"others\":[{\"projects\":[{\"rootPath\":\"/b\"}]}]}").others?.map(\.projects.first?.rootPath) == ["/b"])
        }
    }

    /// A session written by another version restores what it has instead of failing as a whole
    @Test func missingAndUnknownKeysAreTolerated() throws {
        let json = Data(#"{"rootPath":"/w/project","openFiles":["/w/project/a.swift"],"bookmarks":{"x":"eA=="}}"#.utf8)
        let session = try JSONDecoder().decode(Session.self, from: json)
        #expect(session.rootPath == "/w/project")
        #expect(session.openFiles == ["/w/project/a.swift"])
        #expect(session.sidebarVisible)
        #expect(session.selections.isEmpty)
        #expect(session.recentFiles.isEmpty)
    }

    /// Two tabs that turn out to be the same file become one, with the cursor of the tab that was active
    @Test func tabsOfTheSameFileAreMerged() {
        let resolve: (String) -> String = { $0 == "/w/alias" ? "/w/real" : $0 }
        var session = Session()
        session.openFiles = ["/w/alias", "/w/real", "/w/other"]
        session.selections = ["/w/alias": 2, "/w/real": 15, "/w/other": 7]
        session.activeFile = "/w/alias"
        var restored = session.restoredTabs(resolve: resolve)
        #expect(restored.tabs == [Session.Tab(path: "/w/real", selection: 2), Session.Tab(path: "/w/other", selection: 7)])
        #expect(restored.active == "/w/real")

        session.openFiles = ["/w/real", "/w/alias"]
        restored = session.restoredTabs(resolve: resolve)
        #expect(restored.tabs == [Session.Tab(path: "/w/real", selection: 2)])

        // With neither active, the first one wins
        session.activeFile = nil
        restored = session.restoredTabs(resolve: resolve)
        #expect(restored.tabs == [Session.Tab(path: "/w/real", selection: 15)])
        #expect(restored.active == nil)
    }
}
