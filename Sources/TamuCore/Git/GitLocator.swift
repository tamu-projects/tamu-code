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

    /// The first candidate that is executable and answers `--version`.
    /// A file can exist and still fail to launch (for example when the sandbox denies execution),
    /// so each candidate is actually run once to make sure.
    package static func locate(candidates: [String] = candidates()) -> URL? {
        var seen = Set<String>()
        for path in candidates where seen.insert(path).inserted {
            if FileManager.default.isExecutableFile(atPath: path), responds(path) { return URL(fileURLWithPath: path) }
        }
        return nil
    }

    private static func responds(_ path: String) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = ["--version"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 && String(decoding: data, as: UTF8.self).hasPrefix("git version")
    }
}
