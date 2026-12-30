import Foundation
import WebKit
import Testing

/// Looks again and again until `condition` holds, and says whether it came to.
///
/// The limit is a number of looks, not a time. All tests share the main actor, and on a busy Mac the time can pass
/// before what is waited for had its turn there. Each look waits for such a turn too, so the limit moves along.
@MainActor
func poll(every pause: Duration, looks: Int, _ condition: () async throws -> Bool) async throws -> Bool {
    for _ in 0..<looks {
        if try await condition() { return true }
        try await Task.sleep(for: pause)
    }
    return try await condition()
}

/// Waits until something that arrives from outside the test (a file system event) has happened.
/// Fails after 500 looks (ten seconds or more) instead of hanging.
@MainActor
func settle(_ condition: () -> Bool) async throws {
    try #require(try await poll(every: .milliseconds(20), looks: 500) { condition() }, "timed out")
}

/// Lets queued main-actor tasks run until `condition` holds. For work whose completion the test controls itself
/// (see `Gate`): nothing here depends on a clock.
@MainActor
func drain(until condition: () -> Bool) async throws {
    for _ in 0..<100_000 where !condition() { await Task.yield() }
    try #require(condition())
}

/// Lets queued main-actor tasks run for a while, to show that nothing more happens
@MainActor
func drain() async {
    for _ in 0..<200 { await Task.yield() }
}

/// Holds asynchronous work until the test releases it, one piece at a time, so the test decides the order in
/// which things finish and what each piece returns.
///
/// Waiters are numbered in the order they arrive. Two pieces of work that are under way at the same time reach
/// the gate in no particular order: start the second only after the first has arrived, or give each its own gate.
@MainActor
final class Gate<Value: Sendable> {
    private var waiting: [CheckedContinuation<Value, Never>] = []

    /// Suspends until `release` is called for this waiter, and returns the value given there
    func wait() async -> Value {
        await withCheckedContinuation { waiting.append($0) }
    }

    /// Resumes the waiter that arrived as number `index` (zero-based)
    func release(_ index: Int, _ value: Value) {
        waiting[index].resume(returning: value)
    }

    /// How many waiters have arrived so far
    var arrivals: Int { waiting.count }
}

extension Gate where Value == Void {
    func release(_ index: Int) { release(index, ()) }
}

/// Ends the process that a page runs in, as the system can
@MainActor
func killProcess(of page: WKWebView) throws {
    // Not public. Asked for a key that is not there, it would take the whole run down.
    let key = "_webProcessIdentifier"
    try #require(page.responds(to: NSSelectorFromString(key)))
    let process = try #require(page.value(forKey: key) as? pid_t)
    try #require(process > 0)
    kill(process, SIGKILL)
}
