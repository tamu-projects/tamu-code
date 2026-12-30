import Foundation

/// Path helpers shared by everything that touches the disk.
package enum FilePath {
    /// The real path with every symbolic link resolved. Falls back to the standardized path when it cannot be
    /// resolved (the file does not exist). `resolvingSymlinksInPath` is not used: it strips `/private`.
    package static func canonical(_ url: URL) -> URL {
        guard let resolved = realpath(url.path, nil) else { return url.standardizedFileURL }
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved))
    }

    /// Whether there is a folder at the path, or at the end of the link that is there
    package static func isFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// The path of `url` relative to `folder`, or nil when it is not below it. Compares the paths as they are:
    /// pass canonical URLs.
    package static func relative(_ url: URL, to folder: URL) -> String? {
        part(of: url.path, below: folder.path).map(String.init)
    }

    /// Whether the path leads to something below the folder
    package static func isBelow(_ path: String, _ folder: String) -> Bool { part(of: path, below: folder) != nil }

    /// What of the path comes after the folder and the slash behind it; nil when it does not begin with them.
    /// `hasPrefix` does not tell: it compares characters, and a name that starts with a combining mark makes
    /// one character with the slash before it, so that such a path does not begin with its own folder. Nor
    /// do the bytes: the same letter can be written in two ways (é, or e with an accent after it), and `URL`
    /// writes it differently from what git and the file system's events say. So the path is cut at its
    /// slashes, which are found by their bytes, and as much of it as the folder is long is compared as text.
    private static func part(of path: String, below folder: String) -> Substring? {
        let slash = UInt8(ascii: "/")
        let folder = folder.utf8.last == slash ? folder.dropLast() : folder[...]
        var missing = folder.utf8.count { $0 == slash }
        for place in path.utf8.indices where path.utf8[place] == slash {
            guard missing == 0 else {
                missing -= 1
                continue
            }
            return path[..<place] == folder ? path[path.utf8.index(after: place)...] : nil
        }
        return nil
    }

    /// Whether the path can really be opened for reading. `fileExists` is not enough once the app is sandboxed:
    /// a file outside the granted locations is visible but not readable.
    package static func canRead(_ url: URL) -> Bool { canOpen(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC) }

    /// The same for a folder; false for anything else at the path. What is in the folder can be reached as well: to
    /// list it is another permission, and with that alone every file in it looks as if it were gone.
    package static func canReadFolder(_ url: URL) -> Bool {
        canOpen(url.path + "/.", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    }

    private static func canOpen(_ path: String, _ flags: Int32) -> Bool {
        let fd = open(path, flags)
        guard fd >= 0 else { return false }
        close(fd)
        return true
    }
}
