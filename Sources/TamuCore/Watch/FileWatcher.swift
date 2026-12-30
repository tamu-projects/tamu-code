import CoreServices
import Foundation

/// Watches folders (and everything below them) with FSEvents and reports the changed paths on the main thread.
package final class FileWatcher {
    package struct Event: Sendable, Equatable {
        package let path: String
        /// Everything below the path has to be treated as changed: FSEvents folded many changes into the parent,
        /// or dropped events.
        package let recursive: Bool

        package init(path: String, recursive: Bool = false) {
            self.path = path
            self.recursive = recursive
        }
    }

    private var stream: FSEventStreamRef?
    private let handler: @MainActor @Sendable ([Event]) -> Void

    package init(paths: [String], handler: @escaping @MainActor @Sendable ([Event]) -> Void) {
        self.handler = handler
        var context = FSEventStreamContext(version: 0, info: nil, retain: nil, release: nil, copyDescription: nil)
        context.info = Unmanaged.passUnretained(self).toOpaque()
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, eventFlags, _ in
            guard let info else { return }
            let handler = Unmanaged<FileWatcher>.fromOpaque(info).takeUnretainedValue().handler
            let paths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] ?? []
            let rescan = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
                                                 | kFSEventStreamEventFlagKernelDropped)
            let events = paths.prefix(count).enumerated().map { i, path in
                Event(path: path, recursive: eventFlags[i] & rescan != 0)
            }
            // The stream is scheduled on the main queue, so the callback runs on the main thread
            MainActor.assumeIsolated { handler(events) }
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents
                                             | kFSEventStreamCreateFlagNoDefer)
        stream = FSEventStreamCreate(kCFAllocatorDefault, callback, &context, paths as CFArray,
                                     FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.25, flags)
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            FSEventStreamStart(stream)
        }
    }

    package func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    deinit { stop() }
}

/// Watches one file with kqueue. For a document outside the watched folders (opened on its own, or the target of
/// a link): FSEvents is recursive, so adding the parent folder for one document would bring in unrelated events
/// (a dotfile in the home folder would watch all of it).
/// Use it from the main thread; the handler is called there too.
package final class SingleFileWatcher: @unchecked Sendable {
    private let path: String
    private let handler: @MainActor @Sendable () -> Void
    private var source: DispatchSourceFileSystemObject?
    /// The file being watched (device and inode); nil when nothing could be watched
    private var watched: (device: dev_t, file: ino_t)?

    package init(path: String, handler: @escaping @MainActor @Sendable () -> Void) {
        self.path = path
        self.handler = handler
        arm()
    }

    /// Whether a document needs its own watcher: its real path is not below the watched root. Decided on the
    /// real path, because a path inside the root may be a link that points out of it.
    package static func isNeeded(for file: URL, root: URL?) -> Bool {
        guard let root else { return true }
        return FilePath.relative(FilePath.canonical(file), to: root) == nil
    }

    /// Watches the file that is at the path now (nothing, when there is none)
    private func arm() {
        stop()
        // Opened for events only (it neither reads nor keeps the volume from being ejected). Links are followed.
        let fd = open(path, O_EVTONLY | O_CLOEXEC)
        guard fd >= 0 else { return }
        var st = stat()
        guard fstat(fd, &st) == 0 else {
            close(fd)
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend, .attrib, .delete, .rename, .link, .revoke], queue: .main)
        source.setEventHandler { [weak self] in
            // The queue is main, so this runs on the main thread
            MainActor.assumeIsolated { self?.fired() }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        self.source = source
        watched = (st.st_dev, st.st_ino)
    }

    @MainActor private func fired() {
        // After a replacement (a rename over the file, which is also how the app saves), a deletion or a rename,
        // the descriptor still points at the old file and later changes never arrive. Re-arm before reporting.
        refresh()
        handler()
    }

    /// Watches again when the path means another file than the watched one (replaced, deleted, created again).
    /// True when it does. The caller has to look at the file then: what the system had to say about it goes
    /// with the old watch, and while there was no file nothing was watched.
    @discardableResult
    package func refresh() -> Bool {
        var st = stat()
        let exists = stat(path, &st) == 0
        guard exists ? (watched?.device != st.st_dev || watched?.file != st.st_ino) : watched != nil else { return false }
        arm()
        return true
    }

    package func stop() {
        source?.cancel() // the descriptor is closed when the cancellation completes
        source = nil
        watched = nil
    }

    deinit { source?.cancel() }
}

/// Calls an action once per key, `delay` after the first request; further requests for the same key in between
/// are folded in. The wait is never extended, so a file that keeps changing does not hold up its own check, and
/// one key does not delay another (a single shared timer did both).
@MainActor
package final class KeyedThrottle<Key: Hashable & Sendable> {
    private var pending = Set<Key>()
    private let delay: Duration
    private let sleep: @MainActor (Duration) async -> Void

    /// `sleep` is how to wait (tests replace it to decide the order without a clock)
    package init(delay: Duration, sleep: @escaping @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.delay = delay
        self.sleep = sleep
    }

    package func schedule(_ key: Key, _ action: @escaping @MainActor () -> Void) {
        guard pending.insert(key).inserted else { return }
        Task { [weak self, delay, sleep] in
            await sleep(delay)
            self?.pending.remove(key)
            action()
        }
    }
}
