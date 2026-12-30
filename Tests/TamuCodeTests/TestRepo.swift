import Foundation
import TamuCore

/// A temporary git repository. Commands run through it do not depend on the user's git settings (identity,
/// signing, hooks, default branch name), and may set anything in it: git is allowed there unless `isAllowed` is false.
final class TestRepo {
    let dir: TempDir
    var url: URL { dir.url }

    static let environment = [
        "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.invalid",
        "GIT_COMMITTER_NAME": "Test", "GIT_COMMITTER_EMAIL": "test@example.invalid",
    ]

    init(isAllowed: Bool = true) throws {
        dir = try TempDir()
        try git("init", "-q", "-b", "main")
        if isAllowed { try Self.allowGit(in: url) }
    }

    /// Allows git in the repository the folder is in, whatever is in its settings by now or later
    static func allowGit(in folder: URL) throws {
        // One that asks everywhere, to have the question
        let asking = GitPermissions()
        asking.policy = .always
        guard case .asks(let question) = asking.answer(for: folder) else {
            throw GitClient.Failure(message: "no repository to allow git in")
        }
        GitPermissions.shared.allow(question)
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
