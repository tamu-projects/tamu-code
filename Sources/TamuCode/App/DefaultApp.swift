import AppKit

/// Opens a file in the app the Mac has for it, as a double click in Finder does. A script or a program is
/// opened too, which runs it: that is what its app does with it.
enum DefaultApp {
    /// No app is set to open the file. The system's own words for this only say that the file could not be opened.
    struct Missing: Error {}

    @MainActor
    static func open(_ file: URL) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        // What goes wrong is thrown and reported by the workspace. With this on, the system would put up a
        // dialog of its own for the same thing. (Gatekeeper's questions come up all the same.)
        configuration.promptsUserIfNeeded = false
        do {
            _ = try await NSWorkspace.shared.open(file, configuration: configuration)
        } catch {
            throw isMissing(error) ? Missing() : error
        }
    }

    static func isMissing(_ error: any Error) -> Bool {
        ([error as NSError] + (error as NSError).underlyingErrors.map { $0 as NSError }).contains {
            $0.domain == NSOSStatusErrorDomain && $0.code == Int(kLSApplicationNotFoundErr)
        }
    }
}
