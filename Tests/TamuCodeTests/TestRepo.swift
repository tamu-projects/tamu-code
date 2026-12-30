import Foundation
import TamuCore

/// A temporary git repository. Commands run through it do not depend on the user's git settings (identity,
/// signing, hooks, default branch name).
final class TestRepo {
    let dir: TempDir
    var url: URL { dir.url }

    static let environment = [
        "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.invalid",
        "GIT_COMMITTER_NAME": "Test", "GIT_COMMITTER_EMAIL": "test@example.invalid",
    ]

    init() throws {
        dir = try TempDir()
        try git("init", "-q", "-b", "main")
    }

    @discardableResult
    func git(_ args: String...) throws -> String {
        try GitClient.run(args, in: url, environment: Self.environment)
    }

    func commit(_ message: String) throws {
        try git("add", "-A")
        try git("commit", "-q", "-m", message)
    }
}
