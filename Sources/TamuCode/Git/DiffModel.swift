import Foundation
import Observation
import TamuCore

/// The diff of one file, as the main area shows it. Read-only: it is git's output, not a document, and nothing
/// here can be edited or saved. git runs off the main thread, and a result is used only if it is still the
/// one asked for last.
@MainActor
@Observable
final class DiffModel {
    /// Which diff: the file, where its change comes from, and the repository's top folder its path counts from
    struct Target: Equatable, Sendable {
        let file: ChangedFile
        let source: GitChanges.Source
        let top: URL
    }

    enum State: Equatable, Sendable {
        case loading
        case loaded(GitChanges.Diff)
        /// git could not produce the diff
        case failed
    }

    private(set) var target: Target?
    private(set) var state = State.loading

    /// Tests replace this to decide when a read finishes and what it finds; nil means it failed
    @ObservationIgnored var load: @MainActor (Target) async -> GitChanges.Diff? = { target in
        await Task.detached(priority: .userInitiated) {
            try? GitChanges.diff(of: target.file, from: target.source, top: target.top)
        }.value
    }
    @ObservationIgnored private var generation = 0

    /// Shows another diff. What was shown goes away at once, not when the new one has been read.
    func show(_ target: Target) {
        generation += 1
        let wanted = generation
        self.target = target
        state = .loading
        let load = load
        Task { [weak self] in
            let diff = await load(target)
            guard let self, self.generation == wanted else { return }
            self.state = diff.map(State.loaded) ?? .failed
        }
    }

    func close() {
        generation += 1
        target = nil
        state = .loading
    }
}
