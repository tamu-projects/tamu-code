import Foundation
import Testing
import TamuCore

/// Fake git executables
private extension TempDir {
    var path: String { url.path }

    @discardableResult
    func script(_ name: String, _ body: String, mode: Int = 0o755) throws -> String {
        try file(name, "#!/bin/sh\n\(body)\n", mode: mode).path
    }
}

@Suite struct GitLocatorTests {
    @Test func picksFirstCandidateThatRunsAsGit() throws {
        let s = try TempDir()
        let notExec = try s.script("not-exec", "echo 'git version 1'", mode: 0o644)
        let fails = try s.script("fails", "exit 1")
        let notGit = try s.script("not-git", "echo hello")
        let good = try s.script("good", "echo 'git version 9.9.9'")
        let other = try s.script("other", "echo 'git version 9.9.8'")
        let old = try s.script("old", "echo 'git version 2.39.5 (Apple Git-154)'")
        let found = GitLocator.locate(candidates: [s.path + "/missing", notExec, fails, notGit, old, good, other])
        #expect(found?.path == good)
    }

    @Test func nilWhenNothingUsable() throws {
        let s = try TempDir()
        let fails = try s.script("fails", "exit 1")
        #expect(GitLocator.locate(candidates: [s.path + "/missing", fails]) == nil)
    }

    /// An older git does not know what keeps a folder from running commands, and says nothing about it
    @Test(arguments: [
        ("git version 2.45.1", true), ("git version 2.54.0 (Apple Git-157)\n", true), ("git version 2.98.0\n", true),
        ("git version 2.46", true), ("git version 2.46.0.rc1", true), ("git version 2.46.GIT", true), ("git version 3.0.0", true),
        ("git version 2.45.0", false), ("git version 2.37.1 (Apple Git-137.1)", false), ("git version 1.99.9", false),
        ("git version", false), ("git version x", false), ("hello 2.98.0", false), ("", false),
    ]) func onlyARecentGitIsUsed(_ answer: String, _ isRecent: Bool) {
        #expect(GitLocator.isRecent(answer) == isRecent)
    }

    @Test func theUserIsToldWhichGitIsNeeded() {
        let (major, minor, patch) = GitLocator.oldest
        for language in AppLanguage.allCases {
            #expect(L10n.string(.gitMissingDetail, language).contains("\(major).\(minor).\(patch)"))
        }
    }

    /// The xcrun shim (/usr/bin/git) fails in the sandbox and brings up a dialog on a Mac without the tools, so it is never a candidate
    @Test func neverUsesTheXcrunShim() {
        #expect(!GitLocator.candidates().contains("/usr/bin/git"))
    }

    /// A machine that can build this package has git from Xcode or the Command Line Tools
    @Test func findsInstalledGit() {
        #expect(GitLocator.shared.current != nil)
        #expect(GitLocator.shared.current?.path != "/usr/bin/git")
    }
}
