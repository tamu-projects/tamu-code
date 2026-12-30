import Foundation
import Observation
import TamuCore

/// The state of the search panel. A search starts a moment after the last change of the query, stops the one
/// that is still running, and its result is shown only if nothing changed meanwhile.
@MainActor
@Observable
final class SearchModel {
    /// Told apart by its code units: to `==` on String an "é" and an "e" with a combining accent are one
    /// text, and the search does not find the one for the other
    var query = "" { didSet { if !oldValue.utf16.elementsEqual(query.utf16) { schedule() } } }
    var options = SearchOptions() { didSet { if oldValue != options { schedule() } } }
    private(set) var results: [FileHits] = []
    /// There were more matches than are shown
    private(set) var truncated = false
    /// Files that were too large to search (shown apart from "no results")
    private(set) var skippedLargeFiles = 0
    private(set) var isSearching = false
    /// "Search in files" was called: the panel's field should take the keyboard. The view says when it did.
    private(set) var focusRequested = false

    /// The search itself and the wait before it. Tests replace them to decide the order of things.
    @ObservationIgnored var run: @MainActor (String, SearchOptions, URL, CancellationFlag) async -> ProjectSearch.Outcome = {
        query, options, root, cancel in
        await Task.detached(priority: .userInitiated) {
            ProjectSearch.run(query: query, options: options, root: root, cancel: cancel)
        }.value
    }
    @ObservationIgnored var sleep: @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }

    @ObservationIgnored private var root: URL?
    /// Advances with every scheduled search; a result for an older one is dropped
    @ObservationIgnored private var generation = 0
    /// Stops the running search, git process included
    @ObservationIgnored private var running: CancellationFlag?

    var hitCount: Int { results.reduce(0) { $0 + $1.hits.count } }

    func requestFocus() { focusRequested = true }

    func focusTaken() { focusRequested = false }

    /// The folder was switched: what is shown belongs to the old one
    func reset(root: URL?) {
        self.root = root
        clear()
        schedule()
    }

    private func clear() {
        results = []
        truncated = false
        skippedLargeFiles = 0
    }

    /// Searches again after `delay`. Also called when files changed while the panel is showing.
    func schedule(delay: Duration = .milliseconds(250)) {
        generation += 1
        running?.cancel()
        running = nil
        guard let root, !query.isEmpty else {
            clear()
            isSearching = false
            return
        }
        let wanted = generation
        let query = query, options = options
        let run = run, sleep = sleep
        let cancel = CancellationFlag()
        running = cancel
        isSearching = true
        Task { [weak self] in
            await sleep(delay)
            // Replaced while waiting: do not even start
            guard let self, self.generation == wanted else { return }
            let outcome = await run(query, options, root, cancel)
            guard self.generation == wanted else { return }
            self.results = outcome.results
            self.truncated = outcome.truncated
            self.skippedLargeFiles = outcome.skipped
            self.isSearching = false
            self.running = nil
        }
    }
}
