import Foundation

/// One row of the palette
package enum PaletteItem: Sendable, Equatable {
    /// A file, as a path relative to the folder, with the matched positions (UTF-16) to highlight
    case file(path: String, positions: [Int])
    case command(CommandID)
}

/// What the palette (Quick Open, the command palette) shows, and whether it may be acted on.
///
/// Search results arrive asynchronously and in any order. Two separate facts decide what happens to them:
/// - whether an arriving result is stale: every search gets a generation, and only the latest one is shown;
/// - whether the rows on screen belong to the current query and folder: only then do Return and a click act.
/// They are not the same. While the file list is rebuilt for an unchanged query, a newer search is under way,
/// yet the rows on screen are still results for that query and must keep working.
package struct PaletteState {
    package private(set) var items: [PaletteItem] = []
    /// The folder the shown items were found in (file items are relative to it)
    package private(set) var itemsRoot: URL?
    /// The shown items are results for the current query. False from a change of the query until its first
    /// result arrives: acting then would open a file found for the previous query.
    private var itemsAreCurrent = false
    private var generation = 0

    /// One search, with what it was started for
    package struct Ticket: Sendable, Equatable {
        fileprivate let generation: Int
        package let root: URL?
    }

    package init() {}

    /// The query or the mode changed. The shown items stay on screen but are not acted on any more.
    package mutating func queryChanged(root: URL?) -> Ticket {
        itemsAreCurrent = false
        return begin(root)
    }

    /// The same query is searched again (the file list was rebuilt). The shown items stay valid until the new
    /// result replaces them.
    package mutating func refresh(root: URL?) -> Ticket { begin(root) }

    private mutating func begin(_ root: URL?) -> Ticket {
        generation += 1
        return Ticket(generation: generation, root: root)
    }

    /// The folder was switched. What is shown and what is under way belongs to the old folder: the same relative
    /// path would open another file in the new one.
    package mutating func rootChanged() {
        generation += 1
        clear()
        itemsRoot = nil
    }

    /// There is nothing to show yet (the first file list of the folder is being built). This is not a result.
    package mutating func clear() {
        items = []
        itemsAreCurrent = false
    }

    /// A result arrived. Returns false and changes nothing when it belongs to an older search.
    package mutating func deliver(_ new: [PaletteItem], for ticket: Ticket) -> Bool {
        guard ticket.generation == generation else { return false }
        items = new
        itemsRoot = ticket.root
        itemsAreCurrent = true
        return true
    }

    /// The item Return acts on, or nil when the row may not be acted on. `root` is the folder that is open now.
    package func item(at row: Int, root: URL?) -> PaletteItem? {
        guard itemsAreCurrent, itemsRoot == root, items.indices.contains(row) else { return nil }
        return items[row]
    }

    /// Whether a click may act. The view hands back the item itself and the folder its row was drawn for, not a
    /// row number: by the time the click arrives the rows may have changed, and the row number would open a neighbor.
    package func accepts(_ item: PaletteItem, drawnFor drawnRoot: URL?, root: URL?) -> Bool {
        itemsAreCurrent && drawnRoot == itemsRoot && itemsRoot == root && items.contains(item)
    }
}
