import Foundation
import Testing
import TamuCore

/// What the file tree does to the disk. Throwing away is not here: the real Trash is the user's, and the
/// tests do not put anything into it (the workspace's tests replace it).
@Suite struct FileOperationsTests {
    private func names(_ dir: TempDir, _ folder: String = "") throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: dir.path(folder).path).sorted()
    }

    @Test func aNameIsOneEntryOfAFolder() {
        #expect(FileOperations.name(from: "notes.txt") == "notes.txt")
        #expect(FileOperations.name(from: "  with spaces.md \n") == "with spaces.md")
        #expect(FileOperations.name(from: ".gitignore") == ".gitignore")
        #expect(FileOperations.name(from: "日本語.txt") == "日本語.txt")
        for bad in ["", "   ", ".", "..", "a/b", "/abs", "a\nb", "a\0b", "a\r\nb", "a\u{2028}b"] {
            #expect(FileOperations.name(from: bad) == nil, "\(bad.debugDescription)")
        }
        // A slash with a combining mark after it is one character to Swift, and still a slash in the path
        for bad in ["../\u{301}evil.txt", "a/\u{308}b"] {
            #expect(FileOperations.name(from: bad) == nil, "\(bad.debugDescription)")
        }
    }

    @Test func aNameWithASlashHiddenInACharacterMakesNothingElsewhere() throws {
        let dir = try TempDir()
        let folder = try dir.folder("sub")
        #expect(throws: FileOperations.Failure.invalidName) {
            try FileOperations.createFile(named: "../\u{301}evil.txt", in: folder)
        }
        #expect(throws: FileOperations.Failure.invalidName) {
            try FileOperations.createFolder(named: "../\u{301}evil", in: folder)
        }
        let file = try dir.file("sub/a.txt")
        #expect(throws: FileOperations.Failure.invalidName) { try FileOperations.rename(file, to: "../\u{301}evil.txt") }
        #expect(try dir.entries() == ["sub"])
        #expect(try dir.entries("sub") == ["a.txt"])
    }

    @Test func aFileAndAFolderAreMade() throws {
        let dir = try TempDir()
        let file = try FileOperations.createFile(named: " new.txt ", in: dir.url)
        #expect(file.path == dir.path("new.txt").path)
        #expect(try dir.read("new.txt") == "")
        let folder = try FileOperations.createFolder(named: "sub", in: dir.url)
        #expect(folder.path == dir.path("sub").path)
        #expect(try names(dir) == ["new.txt", "sub"])
        #expect(throws: FileOperations.Failure.invalidName) { try FileOperations.createFile(named: "a/b.txt", in: dir.url) }
        #expect(throws: FileOperations.Failure.invalidName) { try FileOperations.createFolder(named: "..", in: dir.url) }
        #expect(try names(dir) == ["new.txt", "sub"])
    }

    /// Making a file where one is must not empty it
    @Test func makingNeverReplacesWhatIsThere() throws {
        let dir = try TempDir()
        try dir.file("kept.txt", "content\n")
        try dir.file("folder/inside.txt", "inside\n")
        try dir.link("dangling", to: "nowhere")
        for taken in ["kept.txt", "folder", "dangling"] {
            #expect(throws: FileOperations.Failure.nameTaken) { try FileOperations.createFile(named: taken, in: dir.url) }
            #expect(throws: FileOperations.Failure.nameTaken) { try FileOperations.createFolder(named: taken, in: dir.url) }
        }
        #expect(try dir.read("kept.txt") == "content\n")
        #expect(try dir.read("folder/inside.txt") == "inside\n")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: dir.path("dangling").path) == "nowhere")
    }

    @Test func anEntryIsRenamedWhereItIs() throws {
        let dir = try TempDir()
        try dir.file("src/a.txt", "a\n")
        let renamed = try FileOperations.rename(dir.path("src/a.txt"), to: "b.txt")
        #expect(renamed.path == dir.path("src/b.txt").path)
        #expect(try names(dir, "src") == ["b.txt"])
        #expect(try dir.read("src/b.txt") == "a\n")
        // A folder, with what is in it
        #expect(try FileOperations.rename(dir.path("src"), to: "lib").path == dir.path("lib").path)
        #expect(try dir.read("lib/b.txt") == "a\n")
        // Its own name: nothing to do
        #expect(try FileOperations.rename(dir.path("lib"), to: "lib").path == dir.path("lib").path)
        #expect(throws: FileOperations.Failure.invalidName) { try FileOperations.rename(dir.path("lib"), to: "a/b") }
        #expect(try names(dir) == ["lib"])
    }

    /// A rename onto another entry must not make that entry disappear
    @Test func renamingNeverReplacesWhatIsThere() throws {
        let dir = try TempDir()
        try dir.file("a.txt", "a\n")
        try dir.file("b.txt", "b\n")
        try dir.file("one/x.txt", "x\n")
        try dir.folder("empty")
        #expect(throws: FileOperations.Failure.nameTaken) { try FileOperations.rename(dir.path("a.txt"), to: "b.txt") }
        // rename(2) would replace an empty folder with another folder
        #expect(throws: FileOperations.Failure.nameTaken) { try FileOperations.rename(dir.path("one"), to: "empty") }
        #expect(throws: FileOperations.Failure.nameTaken) { try FileOperations.rename(dir.path("a.txt"), to: "one") }
        #expect(try dir.read("a.txt") == "a\n")
        #expect(try dir.read("b.txt") == "b\n")
        #expect(try dir.read("one/x.txt") == "x\n")
        #expect(try names(dir) == ["a.txt", "b.txt", "empty", "one"])
    }

    /// A move onto an entry of the same name must not make that entry disappear, and a folder cannot go
    /// into itself
    @Test func movingNeverReplacesAndNeverGoesIntoItself() throws {
        let dir = try TempDir()
        try dir.file("a.txt", "mine\n")
        try dir.file("lib/a.txt", "theirs\n")
        try dir.file("src/x.txt", "x\n")
        try dir.folder("lib/src") // empty: rename(2) would replace it
        try dir.folder("src/inner")
        #expect(throws: FileOperations.Failure.nameTaken) { try FileOperations.move(dir.path("a.txt"), into: dir.path("lib")) }
        #expect(throws: FileOperations.Failure.nameTaken) { try FileOperations.move(dir.path("src"), into: dir.path("lib")) }
        #expect(throws: FileOperations.Failure.self) { try FileOperations.move(dir.path("src"), into: dir.path("src/inner")) }
        #expect(throws: FileOperations.Failure.self) { try FileOperations.move(dir.path("src"), into: dir.path("src")) }
        #expect(try dir.read("a.txt") == "mine\n")
        #expect(try dir.read("lib/a.txt") == "theirs\n")
        #expect(try dir.read("src/x.txt") == "x\n")
        #expect(try names(dir) == ["a.txt", "lib", "src"])
        #expect(try names(dir, "lib") == ["a.txt", "src"])
    }

    /// On a file system that ignores case the new spelling "exists": it is the entry itself
    @Test func aNameCanChangeItsCaseOnly() throws {
        let dir = try TempDir()
        try dir.file("readme.md", "text\n")
        let renamed = try FileOperations.rename(dir.path("readme.md"), to: "README.md")
        #expect(renamed.lastPathComponent == "README.md")
        #expect(try names(dir) == ["README.md"])
        #expect(try dir.read("README.md") == "text\n")
    }

    /// Two names of one file (hard links) are two entries. Giving one the name of the other is refused like
    /// any name that is taken: only another spelling of its own name has the entry "in its own way". (The
    /// file system says such a rename succeeded and does nothing, and both names stayed.)
    @Test func theOtherNameOfAFileIsATakenName() throws {
        let dir = try TempDir()
        let first = try dir.file("a.txt", "text\n")
        try FileManager.default.linkItem(at: first, to: dir.path("b.txt"))
        try dir.folder("sub")
        try FileManager.default.linkItem(at: first, to: dir.path("sub/a.txt"))
        #expect(throws: FileOperations.Failure.nameTaken) { try FileOperations.rename(first, to: "b.txt") }
        #expect(throws: FileOperations.Failure.nameTaken) { try FileOperations.move(first, into: dir.path("sub")) }
        #expect(try names(dir) == ["a.txt", "b.txt", "sub"])
    }

    /// The same with two names that differ in the case of their letters alone, which a folder can only have on a volume
    /// that tells the cases apart (`TAMU_TEST_VOLUME`)
    @Test func aNameThatDiffersInCaseCanBeAnotherEntry() throws {
        let dir = try TempDir()
        let first = try dir.file("a.txt", "text\n")
        guard (try? FileManager.default.linkItem(at: first, to: dir.path("A.txt"))) != nil else { return }
        #expect(throws: FileOperations.Failure.nameTaken) { try FileOperations.rename(first, to: "A.txt") }
        #expect(try names(dir) == ["A.txt", "a.txt"])
        try FileManager.default.removeItem(at: dir.path("A.txt"))
        #expect(try FileOperations.rename(first, to: "A.txt").lastPathComponent == "A.txt")
        #expect(try names(dir) == ["A.txt"])
    }

    /// A link is an entry of its own: renaming it leaves what it points to alone
    @Test func aLinkIsRenamedItselfNotWhatItPointsTo() throws {
        let dir = try TempDir()
        try dir.file("target.txt", "target\n")
        try dir.link("link.txt", to: "target.txt")
        _ = try FileOperations.rename(dir.path("link.txt"), to: "alias.txt")
        #expect(try names(dir) == ["alias.txt", "target.txt"])
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: dir.path("alias.txt").path) == "target.txt")
        #expect(try dir.read("target.txt") == "target\n")
    }
}
