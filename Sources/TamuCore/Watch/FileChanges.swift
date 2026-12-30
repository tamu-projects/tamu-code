import Foundation

/// What a batch of file events means for the open folder: decided here, without touching any state, so that the
/// rules can be tested on their own.
package struct FileChanges: Equatable, Sendable {
    /// The repository changed (a commit, a checkout, staging): refresh the commit graph and the diff bases
    package var gitChanged = false
    /// Folders whose listing may have changed: the changed paths themselves and their parents
    package var folders: Set<String> = []
    /// Subtrees to read again as a whole (events were dropped or folded into a parent)
    package var rescan: Set<String> = []

    /// Whether anything in the work tree changed (as opposed to the git directory only)
    package var touchesWorkTree: Bool { !folders.isEmpty }

    package init() {}

    /// `root` is the open folder and `gitDirectory` its `.git` directory (both canonical; the git directory may
    /// lie outside the root, for a worktree or a subfolder of a repository).
    package init(_ events: [FileWatcher.Event], root: String?, gitDirectory: String?) {
        func isBelow(_ path: String, _ folder: String) -> Bool { path == folder || FilePath.isBelow(path, folder) }
        for event in events {
            let path = event.path
            if let gitDirectory, isBelow(path, gitDirectory) {
                // Object files and lock files come and go during every git command without changing what is
                // shown. The shared part of a split index gets a new date whenever git reads it, the app's
                // own reads included: counted, each read would bring the next (what is staged is written to
                // `index`). Only the part of the path inside the git directory tells: a folder named
                // "objects" above it says nothing.
                let inside = path.dropFirst(gitDirectory.count)
                let onlyRead = inside.contains("/objects/") || inside.hasSuffix(".lock") || inside.hasPrefix("/sharedindex.")
                if event.recursive || !onlyRead { gitChanged = true }
                continue
            }
            if event.recursive {
                // A folder that contains the git directory changed as a whole (a large checkout)
                if let gitDirectory, FilePath.isBelow(gitDirectory, path) { gitChanged = true }
                if let root, isBelow(path, root) {
                    rescan.insert(path)
                } else {
                    // The path of a dropped-events notice cannot be trusted: read the whole folder again
                    if let root { rescan.insert(root) }
                    gitChanged = gitDirectory != nil
                }
            }
            folders.insert(path)
            folders.insert((path as NSString).deletingLastPathComponent)
        }
    }
}
