import Foundation
import Observation
import TamuCore

/// What the palette needs from the app. Tests replace it.
@MainActor
protocol PaletteHost: AnyObject {
    var rootURL: URL? { get }
    /// Recently opened files, relative to the root, newest first
    var recentPaths: [String] { get }
    var language: AppLanguage { get }
    func paletteOpen(_ url: URL)
    func perform(_ id: CommandID)
    /// `line` is one-based, `column` zero-based
    func paletteReveal(line: Int, column: Int)
    /// The palette closed (the editor takes the focus back)
    func paletteDismissed()
}

/// Quick Open (files), the command palette (`>`) and go to line (`:`) in one input field.
///
/// The ordering rules live in `PaletteState` and `FileListState`; this class only starts the asynchronous work
/// (building the file list, matching) and hands the results to them. See docs/hardening-scope.md.
@MainActor
@Observable
final class PaletteModel {
    enum Mode { case files, commands, goToLine }

    /// How many file rows are shown
    nonisolated static let fileLimit = 60

    private(set) var isPresented = false
    /// Whether the query changed is decided on UTF-16 units, like the matcher sees it
    var query = "" { didSet { if !oldValue.utf16.elementsEqual(query.utf16) { update() } } }
    private(set) var selection = 0
    private(set) var state = PaletteState()
    /// Show "indexing" instead of rows: only while there is nothing to show (the first list is being built)
    private(set) var isIndexing = false
    /// The file list is cut off at its limit, so some files cannot be found here
    private(set) var isTruncated = false

    @ObservationIgnored weak var host: (any PaletteHost)?
    /// Building the file list and matching both run off the main thread. Tests replace them to decide the order
    /// in which they finish.
    @ObservationIgnored var buildListing: @MainActor (URL) async -> FileIndex.Listing = { root in
        await Task.detached(priority: .userInitiated) { FileIndex.build(root: root) }.value
    }
    @ObservationIgnored var matchFiles: @MainActor (String, [String]) async -> [PaletteItem] = { query, files in
        await Task.detached(priority: .userInitiated) {
            FuzzyMatcher.search(query, in: files, limit: PaletteModel.fileLimit)
                .map { .file(path: files[$0.index], positions: $0.positions) }
        }.value
    }
    /// How many pieces of asynchronous work (builds, matches) have started, and how many results have been
    /// handled completely. Tests wait on these instead of on a clock.
    @ObservationIgnored private(set) var asyncStarted = 0
    @ObservationIgnored private(set) var asyncFinished = 0
    @ObservationIgnored private var files = FileListState()

    var items: [PaletteItem] { state.items }
    /// The folder the rows belong to. The view draws it into each row and hands it back with a click.
    var itemsRoot: URL? { state.itemsRoot }

    var mode: Mode {
        if query.hasPrefix(">") { return .commands }
        if query.hasPrefix(":") { return .goToLine }
        return .files
    }

    // MARK: - Opening and closing

    func present(_ mode: Mode) {
        let initial = switch mode {
        case .files: ""
        case .commands: ">"
        case .goToLine: ":"
        }
        isPresented = true
        // Always search again, also when the query is the same as last time
        if query.utf16.elementsEqual(initial.utf16) { update() } else { query = initial }
    }

    func dismiss() {
        isPresented = false
        host?.paletteDismissed()
    }

    // MARK: - Changes from outside

    /// Files were added or removed in the folder. The list is only marked stale: it keeps answering, and the
    /// rows on screen stay, until a rebuild replaces it.
    func invalidateIndex() { files.filesChanged() }

    /// The folder was switched. Everything shown or under way belongs to the old folder.
    func rootChanged() {
        files.rootChanged()
        state.rootChanged()
        selection = 0
        isTruncated = false
        updateIndexing()
        if isPresented { search(refresh: false) }
    }

    // MARK: - Acting

    func moveSelection(_ delta: Int) {
        guard !items.isEmpty else { return }
        selection = (selection + delta + items.count) % items.count
    }

    /// Return. Acts on the selected row only while the rows belong to the current query and folder; there is no
    /// waiting for a result that has not arrived (press again once the rows are there).
    func accept() {
        guard let host else { return }
        if mode == .goToLine {
            let parts = query.dropFirst().trimmingCharacters(in: .whitespaces).split(separator: ":")
            guard let line = parts.first.flatMap({ Int($0) }) else { return }
            let column = parts.dropFirst().first.flatMap { Int($0) } ?? 1
            dismiss()
            // Whatever number was typed: the smallest must not overflow here (the app would go down, and
            // every unsaved edit with it)
            host.paletteReveal(line: line, column: max(column, 1) - 1)
            return
        }
        guard let item = state.item(at: selection, root: host.rootURL) else { return }
        run(item)
    }

    /// A click on a row. `item` is the clicked item itself and `root` the folder the row was drawn for.
    func accept(_ item: PaletteItem, drawnFor root: URL?) {
        guard let host, state.accepts(item, drawnFor: root, root: host.rootURL) else { return }
        run(item)
    }

    private func run(_ item: PaletteItem) {
        guard let host else { return }
        // Right after the mode changed, rows of the previous mode may still be on screen
        switch (mode, item) {
        case (.files, .file(let path, _)):
            guard let root = state.itemsRoot else { return }
            dismiss()
            host.paletteOpen(root.appendingPathComponent(path))
        case (.commands, .command(let id)):
            dismiss()
            host.perform(id)
        default:
            return
        }
    }

    // MARK: - Searching

    /// The query or the mode changed
    private func update() {
        selection = 0
        search(refresh: false)
    }

    private func deliver(_ items: [PaletteItem], for ticket: PaletteState.Ticket) {
        // A new result starts at the top (the selection is not carried over to the new rows)
        if state.deliver(items, for: ticket) { selection = 0 }
    }

    /// `refresh` searches the same query again after the file list was rebuilt; the rows on screen stay valid meanwhile
    private func search(refresh: Bool) {
        guard let host else { return }
        let root = host.rootURL
        let ticket = refresh ? state.refresh(root: root) : state.queryChanged(root: root)
        switch mode {
        case .goToLine:
            deliver([], for: ticket)
        case .commands:
            let wanted = String(query.dropFirst()).trimmingCharacters(in: .whitespaces)
            let commands = CommandID.allCases.filter { $0 != .commandPalette }
            let titles = commands.map { L10n.title($0, host.language) }
            deliver(FuzzyMatcher.search(wanted, in: titles, limit: 100).map { .command(commands[$0.index]) }, for: ticket)
        case .files:
            guard root != nil else {
                deliver([], for: ticket)
                return
            }
            // No list yet: show nothing (not a result) and build the first one
            guard let listing = files.listing?.files else {
                state.clear()
                buildIndex()
                return
            }
            // A stale list still answers; rebuild it in the background
            if files.needsBuild { buildIndex() }
            let wanted = query
            if wanted.isEmpty {
                // Recently opened files first
                let known = Set(listing)
                let recent = host.recentPaths.filter { known.contains($0) }
                let rest = listing.prefix(Self.fileLimit).filter { !recent.contains($0) }
                deliver((recent + rest).prefix(Self.fileLimit).map { .file(path: $0, positions: []) }, for: ticket)
                return
            }
            let match = matchFiles
            asyncStarted += 1
            Task { [weak self] in
                let found = await match(wanted, listing)
                guard let self else { return }
                defer { self.asyncFinished += 1 }
                self.deliver(found, for: ticket)
            }
        }
    }

    /// Starts building the file list unless a build is running (then `FileListState` books a rebuild if needed)
    private func buildIndex() {
        guard let root = host?.rootURL, let ticket = files.begin() else {
            updateIndexing()
            return
        }
        updateIndexing()
        let build = buildListing
        asyncStarted += 1
        Task { [weak self] in
            let listing = await build(root)
            guard let self else { return }
            defer { self.asyncFinished += 1 }
            // A list built while files changed is still used; one built for another folder is not
            let outcome = self.files.finish(ticket, listing, changed: !listing.isIdentical(to: ticket.previous))
            if outcome == .updated { self.isTruncated = listing.truncated }
            self.updateIndexing()
            // Closed, or showing commands: the list waits for the next file search
            guard self.isPresented, self.mode == .files else { return }
            // Build again only when it was asked for: a search came after a change this build did not cover
            if self.files.rebuildRequested, self.files.needsBuild { self.buildIndex() }
            // Search again when the list changed, is the first one, or belonged to the previous folder (which
            // starts the build for the new one). With the same content the rows on screen are left alone:
            // showing them again would move the selection back to the top.
            if outcome != .unchanged { self.search(refresh: true) }
        }
    }

    private func updateIndexing() {
        let waiting = files.listing == nil && files.isBuilding
        if isIndexing != waiting { isIndexing = waiting }
    }
}
