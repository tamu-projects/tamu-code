import Foundation

/// The bitmaps of the app's own icons, kept on disk from one launch to the next. An icon that is drawn from a
/// system symbol leaves the symbol's data in memory for as long as the app runs; one that is read from here
/// does not (`docs/measurements.md`).
///
/// Nothing here is needed: whatever is missing is drawn again. So nothing is ever reported, and a file that
/// cannot be read or written is as good as none.
/// The bitmaps of the user's icons are here too: an SVG among them takes a process of its own to draw. The images they
/// were drawn from are in the `IconStore`.
/// - It lies in the user's Caches folder, which the system and the user may empty at any time.
/// - What the bitmaps depend on beyond their own names is in the stamp (`stamp(executable:)`). Each stamp has a
///   folder of its own, so bitmaps from another version are never shown.
/// - A file is written atomically, and one that has not the size asked for is not used.
/// - When a new stamp's folder is made, those of other stamps are taken away: the regular files in them that
///   are named like a bitmap, then the folder if nothing else is in it. No link is followed.
package struct IconCache: Sendable {
    package let directory: URL
    /// The folder of this stamp
    package let folder: URL

    package init(directory: URL, stamp: String) {
        self.directory = directory
        folder = directory.appendingPathComponent(Self.digest(stamp), isDirectory: true)
    }

    /// In the user's Caches folder, under the app's own name. nil when the running executable cannot be told
    /// from another version of it.
    package static var standard: IconCache? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
              let stamp = stamp(executable: Bundle.main.executableURL) else { return nil }
        return IconCache(directory: caches.appendingPathComponent(AppDefaults.domain).appendingPathComponent("BuiltInIcons"), stamp: stamp)
    }

    /// The app and the system that draw the icons, and the language, which some symbols follow. The app is told
    /// by its executable's size and time and not by its version number, which stays the same between two builds.
    package static func stamp(executable: URL?, system: String = ProcessInfo.processInfo.operatingSystemVersionString,
                              locale: String = Locale.current.identifier) -> String? {
        guard let executable, let values = try? FileManager.default.attributesOfItem(atPath: executable.path),
              let size = values[.size] as? Int, let modified = values[.modificationDate] as? Date else { return nil }
        return [system, locale, String(size), String(modified.timeIntervalSinceReferenceDate)].joined(separator: "\n")
    }

    /// The pixels kept under a name, when there are exactly as many bytes as asked for. Reads a small file.
    package func pixels(_ name: String, count: Int) -> Data? {
        guard let data = try? Data(contentsOf: file(name)), data.count == count else { return nil }
        return data
    }

    /// Blocks on the disk: call from outside the main thread
    package func keep(_ pixels: Data, as name: String) {
        let isNew = !FileManager.default.fileExists(atPath: folder.path)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return }
        if isNew { removeOthers() }
        try? pixels.write(to: file(name), options: .atomic)
    }

    package func file(_ name: String) -> URL { folder.appendingPathComponent(Self.digest(name) + Self.suffix) }

    /// Works on the folders it has opened and not on their paths: a path may lead elsewhere by the time
    /// something is deleted by it. A folder that is a link is not opened, the cache's own included.
    private func removeOthers() {
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let cache = open(directory.path, flags)
        guard cache >= 0 else { return }
        defer { close(cache) }
        for name in Self.names(in: cache) where Self.isDigest(name[...]) && name != folder.lastPathComponent {
            let other = openat(cache, name, flags)
            guard other >= 0 else { continue }
            for image in Self.names(in: other) where Self.isImage(image) {
                var info = stat()
                guard fstatat(other, image, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & S_IFMT == S_IFREG else { continue }
                unlinkat(other, image, 0)
            }
            close(other)
            unlinkat(cache, name, AT_REMOVEDIR) // refused while anything is left in it
        }
    }

    /// What is in an open folder; nothing when it cannot be read
    private static func names(in folder: Int32) -> [String] {
        let copy = fcntl(folder, F_DUPFD_CLOEXEC, 0) // the stream closes the one it is given
        guard copy >= 0 else { return [] }
        guard let stream = fdopendir(copy) else {
            close(copy)
            return []
        }
        defer { closedir(stream) }
        var names: [String] = []
        while let entry = readdir(stream) {
            names.append(withUnsafeBytes(of: &entry.pointee.d_name) {
                String(decoding: $0.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
            })
        }
        return names
    }

    /// Names on disk are digests: nothing in a name can lead out of the folder
    private static func digest(_ text: String) -> String { FileDigest.hex(FileDigest.sha256(Data(text.utf8))) }

    private static func isDigest(_ name: Substring) -> Bool {
        name.utf8.count == 64 && name.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    /// At the end of every bitmap's name. A digest alone is a name that others give their files as well.
    private static let suffix = ".tamuicon"

    private static func isImage(_ name: String) -> Bool {
        name.hasSuffix(suffix) && isDigest(name.dropLast(suffix.count))
    }
}
