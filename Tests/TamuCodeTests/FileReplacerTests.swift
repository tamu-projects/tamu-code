import Foundation
import Testing
import TamuCore

@Suite struct FileReplacerTests {
    /// Where a save would write, with the links on the way resolved; not told is not the same as elsewhere
    @Test func thePlaceOfAFileFollowsTheLinksThatLeadThere() throws {
        let dir = try TempDir()
        let file = try dir.file("real/a.txt")
        func place(_ name: String) -> String? { FileReplacer.place(of: dir.path(name))?.path }
        #expect(place("real/a.txt") == file.path)
        try dir.link("link.txt", to: file.path)
        try dir.link("folder", to: dir.path("real").path)
        #expect(place("link.txt") == file.path)
        #expect(place("folder/a.txt") == file.path)
        // Not there yet: where it would be made, however much of the way is missing
        #expect(place("folder/new.txt") == dir.path("real/new.txt").path)
        #expect(place("folder/sub/deeper/\u{301}new.txt") == dir.path("real/sub/deeper/\u{301}new.txt").path)
        // A link to nothing, in the file's place or on the way, and a link in a circle
        try dir.link("nowhere", to: dir.path("gone").path)
        try dir.link("circle", to: dir.path("circle").path)
        #expect(place("nowhere") == nil)
        #expect(place("nowhere/new.txt") == nil)
        #expect(place("circle") == nil)
        #expect(place("real/a.txt/below a file") == nil)
    }

    private func replace(_ url: URL, _ text: String, modeIfMissing: mode_t? = nil,
                         verify: (FileReplacer.Staged) -> Bool = { _ in true }) throws -> FileReplacer.Outcome {
        try FileReplacer.replace(url, with: Data(text.utf8), modeIfMissing: modeIfMissing, verify: verify)
    }

    @Test func replacesTheContentAndLeavesNoTemporaryFile() throws {
        let dir = try TempDir()
        let file = try dir.file("a.txt", "old")
        #expect(try replace(file, "new") == .replaced)
        #expect(try dir.read("a.txt") == "new")
        #expect(try dir.entries() == ["a.txt"])
    }

    /// The acceptance condition for the replacement method: an executable script and a file only its owner can
    /// read keep their permissions
    @Test(arguments: [0o755, 0o600])
    func keepsThePermissions(mode: Int) throws {
        let dir = try TempDir()
        let file = try dir.file("run.sh", "old", mode: mode)
        #expect(try replace(file, "new") == .replaced)
        #expect(try dir.mode("run.sh") == mode)
        #expect(try dir.read("run.sh") == "new")
    }

    /// A file its owner may not write is not replaced, although the folder would allow it
    @Test func readOnlyFileIsNotReplaced() throws {
        let dir = try TempDir()
        let file = try dir.file("locked.txt", "old", mode: 0o444)
        #expect(throws: (any Error).self) { try replace(file, "new") }
        #expect(try dir.read("locked.txt") == "old")
        #expect(try dir.mode("locked.txt") == 0o444)
        #expect(try dir.entries() == ["locked.txt"])
    }

    @Test func keepsExtendedAttributesAndTheCreationDate() throws {
        let dir = try TempDir()
        let file = try dir.file("a.txt", "old")
        let value = Data("v".utf8)
        #expect(value.withUnsafeBytes { setxattr(file.path, "org.tamucode.test", $0.baseAddress, $0.count, 0, 0) } == 0)
        let created = Date(timeIntervalSince1970: 1_000_000_000)
        try FileManager.default.setAttributes([.creationDate: created], ofItemAtPath: file.path)
        #expect(try replace(file, "new") == .replaced)
        #expect(getxattr(file.path, "org.tamucode.test", nil, 0, 0, 0) == value.count)
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.creationDate] as? Date == created)
    }

    @Test func rejectedVerifyChangesNothing() throws {
        let dir = try TempDir()
        let file = try dir.file("a.txt", "old")
        var staged: String?
        let outcome = try replace(file, "new") {
            // The whole content is already in the temporary file when verify runs
            staged = try? String(contentsOf: $0.file, encoding: .utf8)
            return false
        }
        #expect(outcome == .rejected)
        #expect(staged == "new")
        #expect(try dir.read("a.txt") == "old")
        #expect(try dir.entries() == ["a.txt"])
    }

    @Test func replacesTheLinkTargetAndKeepsTheLink() throws {
        let dir = try TempDir()
        try dir.file("real/target.txt", "old")
        let link = try dir.link("link.txt", to: "real/target.txt")
        var destination: URL?
        let outcome = try replace(link, "new") {
            destination = $0.destination
            return true
        }
        #expect(outcome == .replaced)
        #expect(destination == dir.path("real/target.txt"))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == "real/target.txt")
        #expect(try dir.read("real/target.txt") == "new")
        #expect(try dir.entries() == ["link.txt", "real"])
        #expect(try dir.entries("real") == ["target.txt"])
    }

    /// A link retargeted while saving: replacing would leave the file the path now means unwritten, yet report it
    /// as saved. The content check cannot catch it when the new target happens to hold the base content.
    @Test func linkRetargetedWhileSavingIsRejected() throws {
        let dir = try TempDir()
        try dir.file("a.txt", "base")
        try dir.file("b.txt", "base")
        let link = try dir.link("link.txt", to: "a.txt")
        let outcome = try replace(link, "edited") { _ in
            _ = try? dir.link("link.txt", to: "b.txt")
            return true
        }
        #expect(outcome == .rejected)
        #expect(try dir.read("a.txt") == "base")
        #expect(try dir.read("b.txt") == "base")
        #expect(try dir.entries() == ["a.txt", "b.txt", "link.txt"])
        // Saving again writes to what the path means now
        #expect(try replace(link, "edited") == .replaced)
        #expect(try dir.read("a.txt") == "base")
        #expect(try dir.read("b.txt") == "edited")
    }

    /// A save that is meant for one file replaces that one or none: whether the path led elsewhere already when
    /// the save began or was changed while it wrote, and whether the link is the file's or a folder's on the way
    @Test func aSaveThatIsMeantForOneFileReplacesNoOther() throws {
        for (path, link) in [("link.txt", "link.txt"), ("way/f.txt", "way")] {
            let dir = try TempDir()
            let meant = try dir.file("a/f.txt", "base")
            try dir.file("b/f.txt", "base")
            func lead(to folder: String) { _ = try? dir.link(link, to: link == path ? "\(folder)/f.txt" : folder) }
            func save(_ text: String, verify: () -> Void = {}) throws -> FileReplacer.Outcome {
                try FileReplacer.replace(dir.path(path), with: Data(text.utf8), onlyAt: meant) { _ in
                    verify()
                    return true
                }
            }
            lead(to: "a")
            #expect(try FileReplacer.target(of: dir.path(path)).path == meant.path)
            #expect(try save("one") { lead(to: "b") } == .rejected)
            #expect(try save("one") == .rejected)
            #expect(try dir.read("a/f.txt") + dir.read("b/f.txt") == "basebase")
            lead(to: "a")
            #expect(try save("one") == .replaced)
            #expect(try dir.read("a/f.txt") + dir.read("b/f.txt") == "onebase")
            #expect(try dir.entries("a") + dir.entries("b") == ["f.txt", "f.txt"])
            // The file is gone. Through a folder the path still says where it was; a link to it leads nowhere.
            try FileManager.default.removeItem(at: meant)
            #expect(try save("two") == (link == path ? .rejected : .replaced))
        }
    }

    /// Another folder takes the place of the file's folder, and what has the file's name in there is a link to
    /// nothing. An ordinary save replaces such a link; one that is meant for the file that was moved away does
    /// not. While the folder is the same one, the link in it is what the save is meant for.
    @Test func aSaveThatIsMeantForOneFileReplacesNoLinkToNothingElsewhere() throws {
        for before in [true, false] {
            let dir = try TempDir()
            let file = try dir.file("current/a.txt", "base")
            try dir.folder("other")
            let link = try dir.link("other/a.txt", to: "missing")
            let meant = try FileReplacer.target(of: file)
            func swap() {
                _ = rename(dir.path("current").path, dir.path("old").path)
                _ = try? dir.link("current", to: "other")
            }
            if before { swap() }
            let outcome = try? FileReplacer.replace(file, with: Data("mine".utf8), onlyAt: meant) { _ in
                if !before { swap() }
                return true
            }
            #expect(outcome != .replaced)
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == "missing")
            #expect(try dir.read("old/a.txt") == "base")

            #expect(try FileReplacer.target(of: file).path == link.path)
            #expect(try FileReplacer.replace(file, with: Data("mine".utf8), onlyAt: link) { _ in true } == .replaced)
            #expect(try dir.read("other/a.txt") == "mine")
        }
    }

    /// A save may be told where it can make a file. Where the path leads to another place by now, a file that is
    /// there is replaced, but none is made, and a link to nothing stays.
    @Test func aFileIsMadeOnlyInThePlaceThatWasGiven() throws {
        let dir = try TempDir()
        let file = try dir.file("current/a.txt", "base")
        try dir.folder("other")
        func save(_ creation: FileReplacer.Creation) throws -> FileReplacer.Outcome {
            try FileReplacer.replace(file, with: Data("mine".utf8), creation: creation) { _ in true }
        }
        let place = try #require(FileReplacer.creationPlace(of: file))
        #expect(place.path == file.path)
        try FileManager.default.removeItem(at: file)
        #expect(try save(.never) == .rejected)
        #expect(try save(.only(place)) == .replaced)
        #expect(rename(dir.path("current").path, dir.path("old").path) == 0)
        try dir.link("current", to: "other")
        #expect(try save(.only(place)) == .rejected)
        let link = try dir.link("other/a.txt", to: "missing")
        #expect(try save(.only(place)) == .rejected)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == "missing")
        #expect(FileReplacer.creationPlace(of: file)?.path == link.path)
        try FileManager.default.removeItem(at: link)
        for creation in [FileReplacer.Creation.only(place), .never] {
            try dir.file("other/a.txt", "base")
            #expect(try save(creation) == .replaced)
            #expect(try dir.read("other/a.txt") + dir.read("old/a.txt") == "minemine")
        }
        #expect(try dir.entries("other") + dir.entries("old") == ["a.txt", "a.txt"])
        // No place can be told: that is a failure, whatever is allowed
        try dir.link("current", to: "nowhere")
        for creation in [FileReplacer.Creation.only(place), .never, .anywhere] {
            #expect(throws: POSIXError(.ENOENT, userInfo: [NSFilePathErrorKey: file.path])) { try save(creation) }
        }
    }

    /// The file is there when the save begins, and goes away while the content is written, or a link that leads
    /// nowhere takes its place. The path leads to another folder than when the save was asked for, or to the same.
    /// Without the place, or with none at all, the save makes nothing then either.
    @Test(arguments: [false, true], [false, true])
    func aFileThatGoesAwayWhileSavingIsMadeOnlyWhereItMayBe(isElsewhere: Bool, leavesLink: Bool) throws {
        for mayMake in [true, false] {
            let dir = try TempDir()
            try dir.file("real/a.txt", "base")
            try dir.link("way", to: "real")
            let file = dir.path("way/a.txt"), real = dir.path("real/a.txt")
            let place = isElsewhere ? dir.path("before/a.txt") : real
            let outcome = try FileReplacer.replace(file, with: Data("mine".utf8), creation: mayMake ? .only(place) : .never) { _ in
                try? FileManager.default.removeItem(at: real)
                if leavesLink { _ = try? dir.link("real/a.txt", to: "missing") }
                return true
            }
            let isMade = mayMake && !isElsewhere
            #expect(outcome == (isMade ? .replaced : .rejected))
            #expect((try? dir.read("real/a.txt")) == (isMade ? "mine" : nil))
            #expect(try dir.entries("real") == (isMade || leavesLink ? ["a.txt"] : []))
            #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: real.path))
                == (leavesLink && !isMade ? "missing" : nil))
        }
    }

    /// `realpath` finds a file where the kernel finds none: `file/..` is no folder when `file` is a file. The
    /// link is the file's own, or that of a folder on the way.
    @Test func aPathTheKernelRefusesLeadsToNoFile() throws {
        for (path, link, destination) in [("way/a.txt", "way", "file/../other"), ("a.txt", "a.txt", "file/../other/a.txt")] {
            let dir = try TempDir()
            try dir.file("file")
            let other = try dir.file("other/a.txt", "base")
            try dir.link(link, to: destination)
            let url = dir.path(path)
            #expect(FileReplacer.place(of: url) == nil)
            #expect(throws: (any Error).self) { try FileReplacer.target(of: url) }
            #expect(throws: (any Error).self) { try replace(url, "mine") }
            #expect(throws: (any Error).self) {
                try FileReplacer.replace(url, with: Data("mine".utf8), onlyAt: other) { _ in true }
            }
            #expect(try dir.read("other/a.txt") == "base")
            #expect(try dir.entries("other") == ["a.txt"])
        }
    }

    /// Refused only once the content is being written, the path fails with the reason as well. It is no other
    /// file that could be overwritten, not even when what stands there is not what it was either.
    @Test(arguments: [false, true], [false, true])
    func aPathThatIsRefusedWhileSavingFails(meantForOne: Bool, isWhatItWas: Bool) throws {
        let dir = try TempDir()
        let file = try dir.file("way/a.txt", "base")
        try dir.file("file")
        try dir.file("other/a.txt", "base")
        let error = #expect(throws: POSIXError.self) {
            try FileReplacer.replace(file, with: Data("mine".utf8), onlyAt: meantForOne ? file : nil) { _ in
                _ = rename(dir.path("way").path, dir.path("old").path)
                _ = try? dir.link("way", to: "file/../other")
                return isWhatItWas
            }
        }
        #expect(error?.code == .ENOTDIR)
        #expect(try dir.read("other/a.txt") + dir.read("old/a.txt") == "basebase")
    }

    /// The file is reached through a link of its own, and the folder of that link leads nowhere once the content is
    /// written. There is nothing at the path that could be overwritten, so this is no question for the user either.
    @Test func aPathThatLeadsNowhereByTheEndFails() throws {
        for creation in [FileReplacer.Creation.anywhere, .never] {
            let dir = try TempDir()
            let real = try dir.file("real/a.txt", "base")
            try dir.folder("way")
            let link = try dir.link("way/link.txt", to: real.path)
            let error = #expect(throws: POSIXError.self) {
                try FileReplacer.replace(link, with: Data("mine".utf8), creation: creation) { _ in
                    _ = rename(dir.path("way").path, dir.path("old").path)
                    _ = try? dir.link("way", to: "nowhere")
                    return true
                }
            }
            #expect(error?.code == .ENOENT)
            #expect(try dir.read("real/a.txt") == "base")
            #expect(try dir.entries("real") == ["a.txt"])
        }
    }

    @Test func pathThatBecameALinkWhileSavingIsRejected() throws {
        let dir = try TempDir()
        let file = try dir.file("a.txt", "base")
        try dir.file("b.txt", "other")
        let outcome = try replace(file, "edited") { _ in
            _ = try? dir.link("a.txt", to: "b.txt")
            return true
        }
        #expect(outcome == .rejected)
        #expect(try dir.read("b.txt") == "other")
    }

    @Test func missingDestinationIsCreatedWithTheGivenMode() throws {
        let dir = try TempDir()
        #expect(try replace(dir.path("new.txt"), "text", modeIfMissing: 0o600) == .replaced)
        #expect(try dir.read("new.txt") == "text")
        #expect(try dir.mode("new.txt") == 0o600)
        #expect(try dir.entries() == ["new.txt"])
    }

    /// The file was moved away and a folder made under its name: replacing that would take the folder and
    /// everything in it
    @Test func aFolderInThePlaceOfTheFileIsNeverReplaced() throws {
        let dir = try TempDir()
        try dir.file("a.txt/inner.txt", "kept")
        #expect(throws: (any Error).self) { try replace(dir.path("a.txt"), "new") }
        #expect(try dir.read("a.txt/inner.txt") == "kept")
        #expect(try dir.entries() == ["a.txt"])
        // Nor through a link that leads to a folder
        let link = try dir.link("link.txt", to: "a.txt")
        #expect(throws: (any Error).self) { try replace(link, "new") }
        #expect(try dir.read("a.txt/inner.txt") == "kept")
        #expect(try dir.entries() == ["a.txt", "link.txt"])
    }

    @Test func aFolderThatTakesTheFilesPlaceWhileSavingIsNotReplaced() throws {
        let dir = try TempDir()
        let file = try dir.file("a.txt", "old")
        #expect(throws: (any Error).self) {
            try replace(file, "new") { _ in
                try? FileManager.default.removeItem(at: file)
                _ = try? dir.file("a.txt/inner.txt", "kept")
                return true
            }
        }
        #expect(try dir.read("a.txt/inner.txt") == "kept")
        #expect(try dir.entries() == ["a.txt"])
    }

    /// Nothing was there when the save began. What somebody made there meanwhile is not the document's to
    /// replace: the refusal is the file system's own, as for a rename in the file tree.
    @Test func aFileMadeWhileSavingToAMissingPathIsNotReplaced() throws {
        let dir = try TempDir()
        let outcome = try replace(dir.path("new.txt"), "mine") { _ in
            _ = try? dir.file("new.txt", "theirs")
            return true
        }
        #expect(outcome == .rejected)
        #expect(try dir.read("new.txt") == "theirs")
        #expect(try dir.entries() == ["new.txt"])
    }

    /// The file went away while it was being saved: it is made again, as open to others as it was
    @Test func aFileThatWentAwayWhileSavingIsMadeAgainWithItsPermissions() throws {
        let dir = try TempDir()
        let file = try dir.file("run.sh", "old", mode: 0o755)
        let outcome = try replace(file, "new") { _ in
            try? FileManager.default.removeItem(at: file)
            return true
        }
        #expect(outcome == .replaced)
        #expect(try dir.read("run.sh") == "new")
        #expect(try dir.mode("run.sh") == 0o755)
        #expect(try dir.entries() == ["run.sh"])
    }

    @Test func linkToNothingBecomesARegularFile() throws {
        let dir = try TempDir()
        let link = try dir.link("link.txt", to: "missing.txt")
        #expect(try replace(link, "text") == .replaced)
        #expect(try dir.read("link.txt") == "text")
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == nil)
        #expect(try dir.entries() == ["link.txt"])
    }

    /// realpath would resolve `other/` to the regular file `other`; the kernel refuses to follow it
    @Test func linkTheKernelRefusesToFollowFails() throws {
        let dir = try TempDir()
        try dir.file("other", "untouched")
        let link = try dir.link("link.txt", to: "other/")
        #expect(throws: (any Error).self) { try replace(link, "text") }
        #expect(try dir.read("other") == "untouched")
        #expect(try dir.entries() == ["link.txt", "other"])
    }

    @Test func failureLeavesTheOriginalAndNoTemporaryFile() throws {
        let dir = try TempDir()
        try dir.file("locked/a.txt", "old")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path("locked").path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path("locked").path) }
        #expect(throws: (any Error).self) { try replace(dir.path("locked/a.txt"), "new") }
        #expect(try dir.read("locked/a.txt") == "old")
        #expect(try dir.entries("locked") == ["a.txt"])
    }

    @Test func longFileNameCanBeSaved() throws {
        let dir = try TempDir()
        let name = String(repeating: "n", count: 250) + ".txt"
        let file = try dir.file(name, "old")
        #expect(try replace(file, "new") == .replaced)
        #expect(try dir.read(name) == "new")
    }
}
