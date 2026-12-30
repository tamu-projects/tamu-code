import Foundation

/// The user's settings as a file of JSON, so that they can be read and changed from outside the app (an
/// editor, a script, a coding agent): one object, a key for each setting.
///
/// The file is the user's as much as the app's:
/// - A write changes the keys it is given and keeps every other key as it is, the ones the app does not know
///   included.
/// - A file that is there and cannot be read (not JSON, not an object: perhaps half written by someone) is
///   never written over. It reads as `unreadable`, and writing fails until it can be read again.
/// - It is written atomically: who reads it sees the old file or the new one.
package struct SettingsFile: Sendable {
    package enum Content {
        /// There is no file yet
        case missing
        case values([String: Any])
        case unreadable
    }

    package let url: URL

    package init(url: URL) { self.url = url }

    /// In the user's Application Support, under the app's own name
    package static var standard: SettingsFile? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return SettingsFile(url: support.appendingPathComponent(AppDefaults.domain).appendingPathComponent("settings.json"))
    }

    package func read() -> Content {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard let data = try? Data(contentsOf: url),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .unreadable }
        return .values(object)
    }

    /// Sets the given keys (a nil value takes the key out) and leaves the rest of the file as it is. False
    /// when nothing was written: the file cannot be read, or the disk refused.
    @discardableResult
    package func write(_ changes: [String: Any?]) -> Bool {
        var object: [String: Any]
        switch read() {
        case .missing: object = [:]
        case .values(let current): object = current
        case .unreadable: return false
        }
        for (key, value) in changes { object[key] = value }
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (data + Data("\n".utf8)).write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
