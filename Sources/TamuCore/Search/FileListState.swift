/// How Quick Open keeps its file list.
///
/// The last list that was completed is used until a new one replaces it or the folder changes. A file change does
/// not drop it; it only marks it as stale, and the rebuild runs in the background while the stale list keeps
/// answering. (When changes dropped the list, and a build that saw a change was thrown away, the list never got
/// finished as long as something kept writing: Quick Open stayed unusable in a folder that took 5 to 8 seconds to list.)
package struct FileListState {
    /// The last completed list (possibly stale). nil until the first build of this folder finishes.
    package private(set) var listing: FileIndex.Listing?
    /// Advances on every file change
    private var changes = 0
    /// `changes` when the build of `listing` started
    private var listingChanges = 0
    /// Advances when the folder is switched
    private var root = 0
    package private(set) var isBuilding = false
    /// `changes` when the running build started
    private var buildingChanges = 0
    /// A list was asked for during a build that does not cover the latest changes. Build again when it finishes.
    package private(set) var rebuildRequested = false

    /// One build, with the state it started from
    package struct Ticket: Sendable {
        fileprivate let changes: Int
        fileprivate let root: Int
        /// The list held when the build started (to compare with the new one off the main thread)
        package let previous: FileIndex.Listing?
    }

    package enum Outcome: Equatable {
        /// The build was started for another folder. Its result is not used.
        case discarded
        /// The list was replaced by one with the same content
        case unchanged
        /// The list was replaced by a different one, or is the first one
        case updated
    }

    package init() {}

    /// There is no list, or files changed after its build started
    package var needsBuild: Bool { listing == nil || listingChanges != changes }

    /// Files were added or removed within the same folder
    package mutating func filesChanged() { changes += 1 }

    /// The folder was switched: the list and the result of a running build belong to the old folder
    package mutating func rootChanged() {
        listing = nil
        root += 1
        changes += 1
    }

    /// Starts a build; nil while one is running. If the running build does not cover the changes so far, a
    /// rebuild is booked for when it finishes (otherwise a list asked for during a build that ends with the
    /// same content would never be made).
    package mutating func begin() -> Ticket? {
        guard !isBuilding else {
            if buildingChanges != changes { rebuildRequested = true }
            return nil
        }
        isBuilding = true
        buildingChanges = changes
        rebuildRequested = false
        return Ticket(changes: changes, root: root, previous: listing)
    }

    /// A build finished. Its list is used even when files changed meanwhile, as long as the folder is the same
    /// (`needsBuild` stays true then). `changed` says whether the new list differs from `ticket.previous`.
    package mutating func finish(_ ticket: Ticket, _ new: FileIndex.Listing, changed: Bool) -> Outcome {
        isBuilding = false
        guard ticket.root == root else { return .discarded }
        let first = listing == nil
        listing = new
        listingChanges = ticket.changes
        return first || changed ? .updated : .unchanged
    }
}
