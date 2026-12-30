import Foundation

/// Making, renaming and throwing away files and folders: what the file tree does to the disk, in this one
/// place. (The text of a document is written by `DocumentFile.save` alone; nothing here writes into a file.)
///
/// Nothing here replaces what is already there, and nothing is deleted for good. A path is used as it is
/// given: a symbolic link is renamed or thrown away itself, never what it points to.
package enum FileOperations {
    package enum Failure: Error, Equatable {
        /// Not the name of one entry: empty, ".", "..", or with a slash or a line break in it
        case invalidName
        case nameTaken
        case failed(String)
    }

    /// The name as it will be used, without the white space around it. nil when it cannot name one entry.
    package static func name(from text: String) -> String? {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Scalar by scalar: a slash with a combining mark after it is one character to Swift, and not "/",
        // yet in the path it is a slash, and the name would lead into another folder
        guard !name.isEmpty, name != ".", name != "..",
              !name.unicodeScalars.contains(where: { $0 == "/" || $0 == "\0" || CharacterSet.newlines.contains($0) })
        else { return nil }
        return name
    }

    /// Makes an empty file. Fails when anything has the name already, a link that leads nowhere included.
    package static func createFile(named text: String, in folder: URL) throws -> URL {
        guard let name = name(from: text) else { throw Failure.invalidName }
        let path = folder.path + "/" + name
        let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o666)
        guard descriptor >= 0 else { throw failure(errno) }
        close(descriptor)
        return URL(fileURLWithPath: path)
    }

    package static func createFolder(named text: String, in folder: URL) throws -> URL {
        guard let name = name(from: text) else { throw Failure.invalidName }
        let path = folder.path + "/" + name
        guard mkdir(path, 0o777) == 0 else { throw failure(errno) }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Gives the entry another name in the folder it is in. Fails when another entry has that name; the
    /// refusal is the file system's own (`RENAME_EXCL`), not a look before the rename, which an entry made in
    /// between would get past.
    package static func rename(_ item: URL, to text: String) throws -> URL {
        guard let name = name(from: text) else { throw Failure.invalidName }
        return try relocate(item.path, to: (item.path as NSString).deletingLastPathComponent + "/" + name)
    }

    /// Moves the entry into another folder, under the name it has. Fails when the folder has an entry of
    /// that name, when the folder is the entry itself or lies inside it, and when the folder is on another
    /// volume: there is no copying and deleting here.
    package static func move(_ item: URL, into folder: URL) throws -> URL {
        try relocate(item.path, to: folder.path + "/" + item.lastPathComponent)
    }

    private static func relocate(_ from: String, to: String) throws -> URL {
        let target = URL(fileURLWithPath: to)
        if to == from { return target }
        if renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 { return target }
        var code = errno
        if code == EEXIST, sameEntry(from, to), isOtherSpelling(from, of: to) {
            // Another spelling of its own name, on a file system that ignores case: the entry is in its own way
            if Darwin.rename(from, to) == 0 { return target }
            code = errno
        } else if code == ENOTSUP {
            // A file system that cannot refuse by itself: look first
            var info = stat()
            guard lstat(to, &info) != 0 else { throw Failure.nameTaken }
            if Darwin.rename(from, to) == 0 { return target }
            code = errno
        }
        throw failure(code)
    }

    /// Moves the entry to the Trash, from where it can be put back. Never deletes: when the Trash cannot take
    /// it, this fails and the entry stays.
    package static func trash(_ item: URL) throws {
        do {
            try FileManager.default.trashItem(at: item, resultingItemURL: nil)
        } catch {
            throw Failure.failed(error.localizedDescription)
        }
    }

    private static func sameEntry(_ a: String, _ b: String) -> Bool {
        var first = stat(), second = stat()
        guard lstat(a, &first) == 0, lstat(b, &second) == 0 else { return false }
        return first.st_dev == second.st_dev && first.st_ino == second.st_ino
    }

    /// Whether the two paths name one entry of one folder, spelled differently (the case of the letters,
    /// the form of an accented one). The same file under two names (hard links) is two entries: renaming
    /// one to the other "succeeds" and does nothing, and must be refused as a name that is taken. On a file system
    /// that tells the cases apart, two such names can be in one folder: so the folder is asked what is in it.
    private static func isOtherSpelling(_ a: String, of b: String) -> Bool {
        let first = a as NSString, second = b as NSString, folder = first.deletingLastPathComponent
        guard folder == second.deletingLastPathComponent,
              first.lastPathComponent.lowercased() == second.lastPathComponent.lowercased(),
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return false }
        return names.count { $0.lowercased() == first.lastPathComponent.lowercased() } == 1
    }

    private static func failure(_ code: Int32) -> Failure {
        code == EEXIST ? .nameTaken : .failed(String(cString: strerror(code)))
    }
}
