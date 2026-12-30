import Foundation
import Testing

/// A user defaults domain of its own, gone when the test ends. The real settings are never touched.
///
/// The domain is named by a path, which makes it a file in a temporary folder. One with a plain name is a file
/// in the user's Preferences folder, and that file stays: removing the domain only empties it, and a file that
/// is deleted is written again by the system a moment later. 26,000 of them had piled up.
final class ScratchDefaults {
    private let folder: TempDir
    let name: String
    let defaults: UserDefaults

    init() throws {
        folder = try TempDir()
        name = folder.path("defaults").path
        defaults = try #require(UserDefaults(suiteName: name))
    }
}
