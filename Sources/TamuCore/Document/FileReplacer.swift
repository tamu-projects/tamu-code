import Foundation

/// Replaces a file through a temporary file, so that a reader never sees half-written content and a failure
/// leaves the original untouched. This is the only way the app writes a document.
///
/// The whole content is written first; `verify` runs after that and the replacement follows at once. There is no
/// "verify, then write" path: an outside change made while the content was being written would be overwritten.
///
/// Only a regular file is ever replaced. A folder that has come to stand under the document's name (the file
/// was moved away, a branch was switched) would go with everything in it: that fails, whatever `verify` says.
/// And where nothing was when the save began, nothing is replaced: a file somebody made there meanwhile stays.
package enum FileReplacer {
    package enum Outcome: Sendable, Equatable {
        case replaced
        /// `verify` returned false, the path came to mean a different file while saving, a file was made where
        /// there was none, or there is none to replace and none may be made. Nothing was changed.
        case rejected
    }

    /// What a save may do where there is no file to replace: nothing is there (any more), or a link that leads nowhere
    package enum Creation: Sendable {
        /// It makes a file wherever the path leads
        case anywhere
        /// It makes one in this place and in no other: what `creationPlace(of:)` said when the save was decided
        case only(URL)
        /// It makes none
        case never
    }

    /// The state handed to `verify`
    package struct Staged {
        /// The temporary file, with the whole content written
        package let file: URL
        /// The file that will be replaced (the target, when the path is a symbolic link). Compare against this file.
        package let destination: URL
    }

    /// `modeIfMissing` is the permission to create the file with when the destination is gone (a document that
    /// was deleted while open); nil creates it like any new file.
    ///
    /// `target` is given when the save is meant for one file: what `target(of:)` said of the path when that was
    /// decided. When the path leads elsewhere, before or after the content was written, nothing is replaced.
    ///
    /// `creation` is asked whenever there is no file to replace: when the save begins, and again right before one is
    /// made, because the file can go, and another folder take its place, while the content is written. What it does
    /// not allow is not made, and a link that leads nowhere stays. A file that is there is replaced all the same.
    package static func replace(_ url: URL, with data: Data, modeIfMissing: mode_t? = nil, onlyAt target: URL? = nil,
                                creation: Creation = .anywhere, verify: (Staged) -> Bool) throws -> Outcome {
        guard let destination = try self.destination(of: url, onlyAt: target) else { return .rejected }
        var existing = stat()
        let exists = stat(destination.path, &existing) == 0
        // A destination that exists but cannot be examined (a link to nothing is the one exception) is not replaced blindly
        if !exists, errno != ENOENT { throw failure(errno, destination) }
        if exists { try requireRegularFile(existing, destination) }
        if !exists, try !mayCreate(at: url, creation) { return .rejected }

        // Next to the destination, so that the replacement stays on one volume. The name is not derived from the
        // original name: a long name would exceed the limit. `.nosync` keeps iCloud Drive from uploading it.
        let staged = destination.deletingLastPathComponent()
            .appendingPathComponent(".TamuCode-\(UUID().uuidString.prefix(8)).nosync")
        // Private while the content is written: it must not be readable more widely than the file it replaces
        let isPrivate = exists || modeIfMissing != nil
        let fd = open(staged.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, isPrivate ? 0o600 : 0o666)
        guard fd >= 0 else { throw failure(errno, destination) }
        defer { unlink(staged.path) } // already gone when the replacement succeeded

        do {
            try write(data, to: fd, destination)
            // A missing destination has no attributes to take over; an existing one hands its own over below
            if !exists, let modeIfMissing { _ = fchmod(fd, modeIfMissing) }
            // Receive delayed write errors (a full disk) before replacing. A file system without fsync goes on.
            if fsync(fd) != 0, ![EINVAL, ENOTSUP, EOPNOTSUPP].contains(errno) { throw failure(errno, destination) }
        } catch {
            close(fd)
            throw error
        }
        // close can also report an earlier write failure. Never close twice: the number may already be reused.
        if close(fd) != 0 { throw failure(errno, destination) }

        let isVerified = verify(Staged(file: staged, destination: destination))
        // The path may have been pointed at another file while saving (a link was retargeted, or the path became
        // a link). Replacing now would leave the file the path means today unwritten, yet report it as saved.
        // A path that is refused by now is none to ask about: that fails, with the reason, whatever `verify` said.
        guard let current = try self.destination(of: url, onlyAt: target), current.path == destination.path, isVerified
        else { return .rejected }

        // What stands there is looked at once more, right before it is replaced: `verify` took its time, and
        // it does not look at what kind of thing the destination is
        var now = stat()
        if lstat(destination.path, &now) != 0 {
            guard errno == ENOENT else { throw failure(errno, destination) }
            guard try mayCreate(at: url, creation) else { return .rejected }
            // The file went away while it was being saved: it comes back as open to others as it was
            if exists { _ = chmod(staged.path, existing.st_mode & 0o7777) }
            return try create(destination, from: staged)
        }
        if now.st_mode & S_IFMT == S_IFLNK {
            // The path was resolved above, so this link leads nowhere: a regular file takes its place
            guard try mayCreate(at: url, creation) else { return .rejected }
            if rename(staged.path, destination.path) != 0 { throw failure(errno, destination) }
            return .replaced
        }
        try requireRegularFile(now, destination)
        // A file made here since the save began is not the one that was looked at when the save was decided
        guard exists else { return .rejected }
        // Swaps the two files atomically and carries the permissions, the extended attributes kept on a
        // save (Finder tags), the ACL and the creation date over from the original (measured: docs/hardening-scope.md)
        _ = try FileManager.default.replaceItemAt(destination, withItemAt: staged)
        return .replaced
    }

    /// Puts the written file where there is none. The file system itself refuses when something has the name
    /// by now (`RENAME_EXCL`); a look before the rename would let a file made in between be replaced.
    private static func create(_ destination: URL, from staged: URL) throws -> Outcome {
        if renamex_np(staged.path, destination.path, UInt32(RENAME_EXCL)) == 0 { return .replaced }
        var code = errno
        if code == EEXIST { return .rejected }
        if code == ENOTSUP {
            // A file system that cannot refuse by itself: the look a moment ago has to do
            if rename(staged.path, destination.path) == 0 { return .replaced }
            code = errno
        }
        throw failure(code, destination)
    }

    private static func requireRegularFile(_ info: stat, _ destination: URL) throws {
        let kind = info.st_mode & S_IFMT
        if kind != S_IFREG { throw failure(kind == S_IFDIR ? EISDIR : EFTYPE, destination) }
    }

    /// The file a save replaces: the target when the path is a symbolic link, so that the link itself stays.
    /// A link to nothing is returned as it is and gets replaced by a regular file. A link the kernel refuses to
    /// follow (a loop, a non-folder on the way) fails. So does a path to nothing in a folder that cannot be told.
    package static func destination(of url: URL) throws -> URL {
        var link = stat()
        guard lstat(url.path, &link) == 0 else {
            guard errno == ENOENT else { throw failure(errno, url) }
            guard creationPlace(of: url) != nil else { throw failure(ENOENT, url) }
            return url
        }
        guard link.st_mode & S_IFMT == S_IFLNK else { return url }
        return try followed(url) ?? url
    }

    /// The same for a save that may be meant for one file (`target`): that file, or nil when the path does not
    /// lead there. It is a real path, so a link on the way that changes later does not take the write elsewhere.
    private static func destination(of url: URL, onlyAt target: URL?) throws -> URL? {
        guard let target else { return try destination(of: url) }
        return try self.target(of: url).path == target.path ? target : nil
    }

    /// The real path of what the kernel finds at `url`, links followed. nil when nothing is there, or a link
    /// that leads nowhere. A path the kernel refuses fails.
    private static func followed(_ url: URL) throws -> URL? {
        var target = stat()
        guard stat(url.path, &target) == 0 else {
            if errno == ENOENT { return nil }
            throw failure(errno, url)
        }
        // realpath only names the place and does not judge like the kernel does (it resolves `other/` to a regular
        // file `other`). The kernel followed the path above; make sure the named place is that same file.
        guard let resolved = realpath(url.path, nil) else { throw failure(errno, url) }
        defer { free(resolved) }
        var found = stat()
        guard lstat(resolved, &found) == 0, found.st_dev == target.st_dev, found.st_ino == target.st_ino
        else { throw failure(ENOENT, url) }
        return URL(fileURLWithPath: String(cString: resolved))
    }

    /// The real path of what a save to `url` would replace now, or make. Two paths that lead to one file have
    /// the same, and a path that comes to lead elsewhere gets another. A link that leads nowhere is itself what
    /// a save replaces, so it is told by the folder it lies in. Fails when it cannot be told: nothing may be
    /// taken for the same file then.
    package static func target(of url: URL) throws -> URL {
        if let file = try followed(url) { return file }
        guard let place = creationPlace(of: url) else { throw failure(ENOENT, url) }
        return place
    }

    /// Where a save to `url` makes a file when there is none to replace: under its name in the folder the path
    /// leads to now. A link that leads nowhere is replaced there. nil when it cannot be told.
    package static func creationPlace(of url: URL) -> URL? {
        place(of: url.deletingLastPathComponent())?.appendingPathComponent(url.lastPathComponent)
    }

    /// Whether a save to `url` may make a file now. Where the place cannot be told that is a failure, and no "no":
    /// the path leads nowhere, and nothing can be written there.
    package static func mayCreate(at url: URL, _ creation: Creation) throws -> Bool {
        if case .anywhere = creation { return true }
        guard let now = creationPlace(of: url) else { throw failure(ENOENT, url) }
        guard case .only(let place) = creation else { return false }
        return now.path == place.path
    }

    /// Where the file at `url` lies, or would be made, with every link on the way resolved. nil when it cannot
    /// be told, which says nothing about where it lies: something that cannot be looked at, or a link that leads
    /// nowhere at the moment. (`target` has an answer for that one: what a save replaces. Not where the link
    /// leads once there is something: somebody may be about to make that very file.)
    package static func place(of url: URL) -> URL? {
        do {
            if let file = try followed(url) { return file }
        } catch {
            return nil
        }
        // Nothing is there: its folder says where it would be made
        var entry = stat()
        guard lstat(url.path, &entry) != 0, errno == ENOENT, url.path != "/" else { return nil }
        return place(of: url.deletingLastPathComponent())?.appendingPathComponent(url.lastPathComponent)
    }

    private static func write(_ data: Data, to fd: Int32, _ url: URL) throws {
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let n = Darwin.write(fd, base + offset, raw.count - offset)
                if n < 0 {
                    let code = errno
                    if code == EINTR { continue }
                    throw failure(code, url)
                }
                // Making no progress at all is an error (do not spin)
                if n == 0 { throw failure(EIO, url) }
                offset += n
            }
        }
    }

    private static func failure(_ code: Int32, _ url: URL) -> Error {
        POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO, userInfo: [NSFilePathErrorKey: url.path])
    }
}
