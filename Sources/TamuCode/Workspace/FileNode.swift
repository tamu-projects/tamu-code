import Foundation
import Observation
import TamuCore

/// A node of the file tree. Children are read when the node is first expanded, so a large folder costs nothing
/// until it is opened.
@MainActor
@Observable
final class FileNode: Identifiable {
    let url: URL
    let isDirectory: Bool
    private(set) var children: [FileNode]?
    private(set) var isExpanded = false
    nonisolated var id: URL { url }

    init(url: URL, isDirectory: Bool) {
        self.url = url
        self.isDirectory = isDirectory
    }

    func setExpanded(_ value: Bool) {
        isExpanded = value
        if value, isDirectory, children == nil { children = readChildren(reusing: [:]) }
    }

    /// Folders first, then by name without regard to case. `.git` and `.DS_Store` are not shown.
    private func readChildren(reusing existing: [String: FileNode]) -> [FileNode] {
        let keys: [URLResourceKey] = [.isDirectoryKey]
        let keySet = Set(keys)
        let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: [])) ?? []
        // The sort key is made once per item. Making it inside the comparison (the name taken from the URL and
        // lowercased, twice per comparison) took 107 ms for a folder of 5,000 files, on the main thread
        var rows: [(node: FileNode, rank: Int, name: String)] = []
        rows.reserveCapacity(items.count)
        for item in items {
            let name = item.lastPathComponent
            if name == ".git" || name == ".DS_Store" { continue }
            let isDirectory = (try? item.resourceValues(forKeys: keySet).isDirectory) ?? false
            // The node that was there is kept (what was expanded stays expanded), unless the name now
            // stands for the other kind of thing: a file that came back as a folder could not be opened
            let node = existing[item.path].flatMap { $0.isDirectory == isDirectory ? $0 : nil }
                ?? FileNode(url: item, isDirectory: isDirectory)
            rows.append((node, node.isDirectory ? 0 : 1, name.lowercased()))
        }
        rows.sort { ($0.rank, $0.name) < ($1.rank, $1.name) }
        return rows.map(\.node)
    }

    /// Reads the changed folders again, but only those that were already read; nodes that still exist are kept,
    /// so what was expanded stays expanded. Below `trees` every loaded folder is read again: no separate events
    /// arrive for their contents. True when a folder that was read again lists other entries than before
    /// (something came, went or was renamed): a file that was only written to changes no listing. `counts`
    /// can leave folders out of that answer (they are read again all the same).
    @discardableResult
    func reloadLoaded(in folders: Set<String>, under trees: Set<String> = [],
                      counting counts: (String) -> Bool = { _ in true }) -> Bool {
        guard isDirectory, let current = children else { return false }
        let path = url.path
        var changed = false
        if folders.contains(path) || trees.contains(where: { path == $0 || FilePath.isBelow(path, $0) }) {
            let fresh = readChildren(reusing: Dictionary(current.map { ($0.url.path, $0) }, uniquingKeysWith: { a, _ in a }))
            // The same nodes in the same order: nothing came, went, was renamed or became another kind
            changed = !fresh.elementsEqual(current, by: ===) && counts(path)
            children = fresh
        }
        for child in children ?? [] where child.isDirectory {
            if child.reloadLoaded(in: folders, under: trees, counting: counts) { changed = true }
        }
        return changed
    }
}
