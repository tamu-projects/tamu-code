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
        let other = try s.script("other", "echo 'git version 1.0'")
        let found = GitLocator.locate(candidates: [s.path + "/missing", notExec, fails, notGit, good, other])
        #expect(found?.path == good)
    }

    @Test func nilWhenNothingUsable() throws {
        let s = try TempDir()
        let fails = try s.script("fails", "exit 1")
        #expect(GitLocator.locate(candidates: [s.path + "/missing", fails]) == nil)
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
