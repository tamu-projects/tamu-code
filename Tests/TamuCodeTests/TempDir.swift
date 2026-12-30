import Foundation
import TamuCore

/// A temporary folder that is removed when the test ends. `url` is the canonical path, so paths can be compared
/// with what the code under test returns.
///
/// Set `TAMU_TEST_VOLUME` to a mount point to create the folders there instead, to see how saving behaves on
/// another file system (exFAT has no permissions and no symbolic links, so the tests for those fail there).
final class TempDir {
    let url: URL

    init() throws {
        let parent = ProcessInfo.processInfo.environment["TAMU_TEST_VOLUME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory
        let base = parent.appendingPathComponent("tamu-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        url = FilePath.canonical(base)
    }

    deinit {
        // A test may have made a folder read-only
        _ = try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        try? FileManager.default.removeItem(at: url)
    }

    func path(_ name: String) -> URL { url.appendingPathComponent(name) }

    @discardableResult
    func file(_ name: String, _ content: String = "", mode: Int? = nil) throws -> URL {
        try file(name, Data(content.utf8), mode: mode)
    }

    @discardableResult
    func file(_ name: String, _ data: Data, mode: Int? = nil) throws -> URL {
        let target = path(name)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: target)
        if let mode { try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: target.path) }
        return target
    }

    @discardableResult
    func folder(_ name: String) throws -> URL {
        let target = path(name)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        return target
    }

    /// Creates (or retargets) a symbolic link
    @discardableResult
    func link(_ name: String, to destination: String) throws -> URL {
        let target = path(name)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.createSymbolicLink(atPath: target.path, withDestinationPath: destination)
        return target
    }

    func read(_ name: String) throws -> String { String(decoding: try Data(contentsOf: path(name)), as: UTF8.self) }

    /// Everything in the folder, hidden files included (a leftover temporary file shows up here)
    func entries(_ name: String = "") throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: name.isEmpty ? url.path : path(name).path).sorted()
    }

    func mode(_ name: String) throws -> Int {
        (try FileManager.default.attributesOfItem(atPath: path(name).path)[.posixPermissions] as? Int) ?? -1
    }
}
