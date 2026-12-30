import Foundation

/// Finds the real git executable installed on this Mac. The result is cached; `relocate()` searches again.
/// `/usr/bin/git` (the xcrun shim) is never a candidate: it always fails inside the App Sandbox, and on a Mac
/// without the developer tools every run brings up the install dialog.
/// The first lookup runs the candidates, so call it off the main thread.
package final class GitLocator: @unchecked Sendable {
    package static let shared = GitLocator()

    private let lock = NSLock()
    private var located = false
    private var url: URL?

    package var current: URL? {
        lock.withLock {
            if !located {
                url = Self.locate()
                located = true
            }
            return url
        }
    }

    package func relocate() -> URL? {
        lock.withLock { located = false }
        return current
    }

    /// Search order: the developer directory selected with xcode-select → Command Line Tools → Xcode → Homebrew.
    package static func candidates() -> [String] {
        var list: [String] = []
        if let dev = try? FileManager.default.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link") {
            list.append(dev + "/usr/bin/git")
        }
        return list + [
            "/Library/Developer/CommandLineTools/usr/bin/git",
            "/Applications/Xcode.app/Contents/Developer/usr/bin/git",
            "/opt/homebrew/bin/git",
            "/usr/local/bin/git",
        ]
    }

    /// The first git that has what the app keeps itself safe with: it can be told not to take a folder for a repository
    /// that only looks like one (`safe.bareRepository`, 2.38), and one that serves a remote on this disk fetches nothing
    /// for it by itself (2.45.1; older series got that too, and are not told apart here). An older one
    /// passes over both without a word.
    package static let oldest = (2, 45, 1)

    /// The first candidate that is executable, answers `--version` and is not older than `oldest`.
    /// A file can exist and still fail to launch (for example when the sandbox denies execution),
    /// so each candidate is actually run once to make sure.
    package static func locate(candidates: [String] = candidates()) -> URL? {
        var seen = Set<String>()
        for path in candidates where seen.insert(path).inserted {
            if FileManager.default.isExecutableFile(atPath: path), let answer = answer(of: path), isRecent(answer) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    /// Whether what git says of its version ("git version 2.54.0 (Apple Git-157)") is `oldest` or later
    package static func isRecent(_ answer: String) -> Bool {
        let prefix = "git version "
        guard answer.hasPrefix(prefix) else { return false }
        // Not every part has to be a number ("2.46.0.rc1", "2.46.GIT")
        let parts = answer.dropFirst(prefix.count).prefix { !$0.isWhitespace }.split(separator: ".").map { Int($0) ?? 0 }
        guard parts.count >= 2 else { return false }
        return (parts[0], parts[1], parts.count > 2 ? parts[2] : 0) >= oldest
    }

    /// What it says when it is asked for its version; nil when it cannot be run
    private static func answer(of path: String) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = ["--version"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
}
