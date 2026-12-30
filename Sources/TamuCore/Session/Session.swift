import Foundation

/// Where the app keeps its settings and the session.
package enum AppDefaults {
    package static let domain = "org.tamucode.TamuCode"

    /// Always the app's own domain. Inside the .app bundle that is `.standard`. An executable started outside a
    /// bundle (`swift run`) would get a domain named after the executable, which the previous implementation
    /// also wrote to, so the domain is named explicitly there.
    package static var store: UserDefaults {
        Bundle.main.bundleIdentifier == domain ? .standard : UserDefaults(suiteName: domain) ?? .standard
    }
}

/// The state to come back to on the next launch: the folder, the open files and where the cursor was.
package struct Session: Codable, Equatable, Sendable {
    package var rootPath: String?
    package var openFiles: [String] = []
    package var activeFile: String?
    /// The side panel that was showing (the views define the names)
    package var panel: String?
    package var sidebarVisible = true
    /// Cursor offset per file path
    package var selections: [String: Int] = [:]
    /// Recently opened files, relative to the root, newest first
    package var recentFiles: [String] = []

    package init() {}

    /// Every key is optional, so that a session written by another version still restores what it has
    package init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rootPath = try c.decodeIfPresent(String.self, forKey: .rootPath)
        openFiles = try c.decodeIfPresent([String].self, forKey: .openFiles) ?? []
        activeFile = try c.decodeIfPresent(String.self, forKey: .activeFile)
        panel = try c.decodeIfPresent(String.self, forKey: .panel)
        sidebarVisible = try c.decodeIfPresent(Bool.self, forKey: .sidebarVisible) ?? true
        selections = try c.decodeIfPresent([String: Int].self, forKey: .selections) ?? [:]
        recentFiles = try c.decodeIfPresent([String].self, forKey: .recentFiles) ?? []
    }

    package struct Tab: Equatable, Sendable {
        package let path: String
        package let selection: Int

        package init(path: String, selection: Int) {
            self.path = path
            self.selection = selection
        }
    }

    /// The tabs to open again. The recorded paths are made real with `resolve` (as when opening a file: a path
    /// may have become a symbolic link since), and paths that turn out to be the same file become one tab, with
    /// the cursor of the one that was active, or else of the first.
    package func restoredTabs(resolve: (String) -> String) -> (tabs: [Tab], active: String?) {
        var tabs: [Tab] = []
        var index: [String: Int] = [:]
        for file in openFiles {
            let path = resolve(file)
            let selection = selections[file] ?? 0
            if let i = index[path] {
                if file == activeFile { tabs[i] = Tab(path: path, selection: selection) }
            } else {
                index[path] = tabs.count
                tabs.append(Tab(path: path, selection: selection))
            }
        }
        return (tabs, activeFile.map(resolve))
    }
}

/// The projects that were open in a window, in the order of their tabs, and which of them was in front
package struct ProjectSessions: Codable, Equatable, Sendable {
    package var projects: [Session]
    /// The place in `projects` of the one that was in front
    package var front: Int
    /// Where the window was on the screen, in AppKit's own notation
    package var frame: String?
    /// The other windows, in the record of the one that was used last, and in the order in which they were used, the
    /// latest first. A version that knows of one window only reads that one.
    package var others: [ProjectSessions]?

    package init(projects: [Session], front: Int, frame: String? = nil, others: [ProjectSessions]? = nil) {
        self.projects = projects
        self.front = front
        self.frame = frame
        self.others = others
    }

    private struct Readable<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }

    /// A project that cannot be read (another version wrote it) is left out, and the others come back. So is a
    /// window, the first included: the others are in its record.
    package init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let entries = (try? c.decode([Readable<Session>].self, forKey: .projects))?.map(\.value) ?? []
        let front = (try? c.decodeIfPresent(Int.self, forKey: .front)) ?? 0
        projects = entries.compactMap { $0 }
        self.front = entries.prefix(max(front, 0)).count { $0 != nil }
        frame = try? c.decodeIfPresent(String.self, forKey: .frame)
        others = (try? c.decodeIfPresent([Readable<ProjectSessions>].self, forKey: .others))?.compactMap(\.value)
            .filter { !$0.projects.isEmpty }
    }
}

/// Reads and writes the sessions as JSON in the user defaults.
package struct SessionStore {
    private static let key = "projects"
    /// Where the session was while a window had one project. It is read once more, as the only project, and goes
    /// away with the first save.
    private static let singleKey = "session"
    private let defaults: UserDefaults

    package init(defaults: UserDefaults) { self.defaults = defaults }

    package func load() -> ProjectSessions? {
        if let data = defaults.data(forKey: Self.key) {
            return try? JSONDecoder().decode(ProjectSessions.self, from: data)
        }
        guard let data = defaults.data(forKey: Self.singleKey),
              let session = try? JSONDecoder().decode(Session.self, from: data) else { return nil }
        return ProjectSessions(projects: [session], front: 0)
    }

    package func save(_ sessions: ProjectSessions) {
        guard let data = try? JSONEncoder().encode(sessions) else { return }
        defaults.set(data, forKey: Self.key)
        defaults.removeObject(forKey: Self.singleKey)
    }
}
