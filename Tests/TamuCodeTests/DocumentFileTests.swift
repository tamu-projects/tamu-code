import Foundation
import Testing
import TamuCore

@Suite struct DocumentFileTests {
    /// Loads a file and returns the state together with the text an editor would show
    private func open(_ url: URL) -> (DocumentFile, String) {
        var file = DocumentFile(url: url)
        let text = file.load() ?? ""
        return (file, text)
    }

    private func saveError(_ file: inout DocumentFile, _ text: String, overwriting found: DocumentFile.FoundVersion? = nil) -> DocumentFile.SaveError? {
        do {
            try file.save(text: text, overwriting: found)
            return nil
        } catch {
            return error
        }
    }

    private func isConflict(_ error: DocumentFile.SaveError?) -> Bool { found(error) != nil }

    /// The version a refused save is about: handed back, it is the user's "yes" to that version
    private func found(_ error: DocumentFile.SaveError?) -> DocumentFile.FoundVersion? {
        if case .conflict(let found) = error { return found }
        return nil
    }

    /// Changes the modification date without changing the content
    private func touch(_ url: URL) throws {
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: url.path)
    }

    // MARK: - Loading and saving

    @Test func keepsEncodingAndLineEndingAcrossASave() throws {
        let dir = try TempDir()
        let original = try #require("日本語\r\n二行目\r\n".data(using: .shiftJIS))
        let url = try dir.file("sjis.txt", original)
        var (file, text) = open(url)
        #expect(file.content == .text)
        #expect(file.encoding == .shiftJIS)
        #expect(file.lineEnding == .crlf)
        #expect(text == "日本語\n二行目\n")
        #expect(!file.isDirty)

        file.textEdited()
        #expect(file.isDirty)
        #expect(try file.save(text: "日本語\n三行目\n") == .saved)
        #expect(!file.isDirty)
        #expect(try Data(contentsOf: url) == "日本語\r\n三行目\r\n".data(using: .shiftJIS))
    }

    /// The cheap look must never say "nothing changed" where the full one would do something
    @Test func aFileIsAsLastSeenOnlyWhileNothingChanged() throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "base\n")
        var (file, _) = open(url)
        #expect(file.isAsLastSeen)
        // Permissions alone: they are what a file that is made again gets
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #expect(!file.isAsLastSeen)
        #expect(file.checkDisk() == .unchanged)
        #expect(file.isAsLastSeen)
        try touch(url)
        #expect(!file.isAsLastSeen)
        #expect(file.checkDisk() == .unchanged)
        #expect(file.isAsLastSeen)
        // A change that is pending is looked at every time
        file.textEdited()
        try Data("theirs\n".utf8).write(to: url)
        _ = file.checkDisk()
        #expect(file.changedOnDisk)
        #expect(!file.isAsLastSeen)
        try FileManager.default.removeItem(at: url)
        #expect(!file.isAsLastSeen)
        _ = file.checkDisk()
        #expect(!file.isAsLastSeen)
        // One that could not be read has nothing to compare with
        let (missing, _) = open(dir.path("missing.txt"))
        #expect(!missing.isAsLastSeen)
    }

    /// As long as the saved text, and another one all the same
    @Test func aTextOfTheSameLengthIsNotTakenForTheSavedOne() throws {
        let dir = try TempDir()
        let (file, text) = open(try dir.file("a.txt", "caf\u{E9} \u{1F600}\n"))
        #expect(file.isSavedText(text))
        #expect(!file.isSavedText("cafe \u{1F600}\n"))
        #expect(!file.isSavedText("caf\u{E9} \u{1F601}\n"))
        #expect(!file.isSavedText("cafe\u{301} \u{1F600}\n"))
        #expect(!file.isSavedText(""))
    }

    @Test func unchangedDocumentIsNotRewritten() throws {
        let dir = try TempDir()
        // Mixed line endings survive a save that has nothing to write
        let url = try dir.file("mixed.txt", "a\r\nb\nc\r\n")
        var (file, text) = open(url)
        let before = DiskStamp(url)
        #expect(try file.save(text: text) == .unchanged)
        #expect(DiskStamp(url) == before)
        #expect(try dir.read("mixed.txt") == "a\r\nb\nc\r\n")
    }

    @Test func strayCarriageReturnIsNormalizedOnSave() throws {
        let dir = try TempDir()
        let url = try dir.file("crlf.txt", "a\r\nb\r\n")
        var (file, _) = open(url)
        file.textEdited()
        try file.save(text: "a\r\nb\nc\n")
        #expect(try dir.read("crlf.txt") == "a\r\nb\r\nc\r\n")
    }

    @Test func changingTheEncodingOrLineEndingMakesItUnsaved() throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "a\nb\n")
        var (file, text) = open(url)
        file.lineEnding = .crlf
        #expect(file.isDirty)
        file.lineEnding = .lf
        #expect(!file.isDirty)
        file.encoding = .utf16LE
        #expect(file.isDirty)
        try file.save(text: text)
        #expect(!file.isDirty)
        #expect(try Data(contentsOf: url) == TextEncoding.utf16LE.encode("a\nb\n"))
    }

    @Test func unencodableTextIsNotWritten() throws {
        let dir = try TempDir()
        let url = try dir.file("latin.txt", Data([0x63, 0x61, 0x66, 0xE9]))
        var (file, _) = open(url)
        #expect(file.encoding == .latin1)
        file.textEdited()
        guard case .unencodable = saveError(&file, "日本語") else {
            Issue.record("expected unencodable")
            return
        }
        #expect(try Data(contentsOf: url) == Data([0x63, 0x61, 0x66, 0xE9]))
        #expect(file.isDirty)
    }

    @Test func nonTextContentIsReportedAndNotSaved() throws {
        let dir = try TempDir()
        var (binary, _) = open(try dir.file("b.bin", Data([0x00, 0x01, 0x02])))
        #expect(binary.content == .binary)
        guard case .notText = saveError(&binary, "") else {
            Issue.record("expected notText")
            return
        }
        let (missing, _) = open(dir.path("missing.txt"))
        #expect(missing.content == .unreadable)
    }

    /// `==` on String is canonical equivalence: this edit would count as "no change" and be lost on close
    @Test func canonicallyEquivalentEditIsAChange() throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "caf\u{E9}\n")
        var (file, _) = open(url)
        let edited = "cafe\u{301}\n"
        #expect(!file.isSavedText(edited))
        file.textEdited()
        #expect(try file.save(text: edited) == .saved)
        #expect(try Data(contentsOf: url) == Data(edited.utf8))
    }

    @Test func textPutBackToTheSavedOneNeedsNoWrite() throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "text\n")
        var (file, text) = open(url)
        file.textEdited()
        #expect(file.isDirty)
        #expect(try file.save(text: text) == .unchanged)
        #expect(!file.isDirty)
    }

    // MARK: - Conflicts

    @Test func outsideChangeIsAConflictUntilOverwritten() throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "base\n")
        var (file, _) = open(url)
        file.textEdited()
        try Data("theirs and longer\n".utf8).write(to: url)
        let theirs = try #require(found(saveError(&file, "mine\n")))
        #expect(try dir.read("a.txt") == "theirs and longer\n")
        #expect(file.isDirty)
        #expect(try dir.entries() == ["a.txt"])
        #expect(saveError(&file, "mine\n", overwriting: theirs) == nil)
        #expect(try dir.read("a.txt") == "mine\n")
        #expect(!file.isDirty)
    }

    /// The user is asked about one version. What was written while the question was up is not that version:
    /// it is asked about again, not written over.
    @Test func overwritingIsForTheVersionThatWasAskedAbout() throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "base\n")
        var (file, _) = open(url)
        file.textEdited()
        try Data("theirs\n".utf8).write(to: url)
        let first = try #require(found(saveError(&file, "mine\n")))
        try Data("theirs, later\n".utf8).write(to: url)
        let second = try #require(found(saveError(&file, "mine\n", overwriting: first)))
        #expect(try dir.read("a.txt") == "theirs, later\n")
        #expect(file.isDirty)
        // Another save has been refused since, over the later version. The answer to the first question is still
        // about the first version.
        #expect(isConflict(saveError(&file, "mine\n", overwriting: first)))
        #expect(try dir.read("a.txt") == "theirs, later\n")
        #expect(saveError(&file, "mine\n", overwriting: second) == nil)
        #expect(try dir.read("a.txt") == "mine\n")
        #expect(!file.isDirty)
    }

    /// The same size as what was asked about, and other content
    @Test func overwritingComparesTheContentOfWhatWasAskedAbout() throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "base\n")
        var (file, _) = open(url)
        file.textEdited()
        try Data("THEIRS\n".utf8).write(to: url)
        let theirs = try #require(found(saveError(&file, "mine\n")))
        try Data("theirs\n".utf8).write(to: url)
        #expect(isConflict(saveError(&file, "mine\n", overwriting: theirs)))
        #expect(try dir.read("a.txt") == "theirs\n")
    }

    /// Nothing is in the way any more: the answer still stands, and the question does not come again
    @Test func aFileThatWentAwayOrCameBackWhileTheQuestionWasUpIsWritten() throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "base\n")
        var (file, _) = open(url)
        file.textEdited()
        try Data("theirs\n".utf8).write(to: url)
        let theirs = try #require(found(saveError(&file, "mine\n")))
        try FileManager.default.removeItem(at: url)
        #expect(saveError(&file, "mine\n", overwriting: theirs) == nil)
        #expect(try dir.read("a.txt") == "mine\n")

        // The outside change was taken back while the question was up: the disk holds the base again
        file.textEdited()
        try Data("theirs\n".utf8).write(to: url)
        let again = try #require(found(saveError(&file, "mine again\n")))
        try Data("mine\n".utf8).write(to: url)
        #expect(saveError(&file, "mine again\n", overwriting: again) == nil)
        #expect(try dir.read("a.txt") == "mine again\n")
    }

    /// A file that cannot be read cannot be compared. Told to overwrite it, the save goes on to the file
    /// itself (and fails there) instead of asking again for ever.
    @Test func aFileThatCannotBeReadDoesNotKeepAskingToBeOverwritten() throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "base\n")
        var (file, _) = open(url)
        file.textEdited()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
        let unread = try #require(found(saveError(&file, "mine\n")))
        #expect(!isConflict(saveError(&file, "mine\n", overwriting: unread)))
    }

    /// The file was moved away and a folder made under its name. No answer makes the save replace the folder.
    @Test func aFolderUnderTheDocumentsNameIsNotReplacedWhateverIsAnswered() throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "base\n")
        var (file, _) = open(url)
        file.textEdited()
        // The question was about a file, and the folder came while it was up
        try Data("theirs\n".utf8).write(to: url)
        let theirs = try #require(found(saveError(&file, "mine\n")))
        try FileManager.default.removeItem(at: url)
        try dir.file("a.txt/inner.txt", "kept")
        #expect(saveError(&file, "mine\n") != nil)
        guard case .write = saveError(&file, "mine\n", overwriting: theirs) else {
            Issue.record("expected a failed write")
            return
        }
        #expect(try dir.read("a.txt/inner.txt") == "kept")
        #expect(try dir.entries() == ["a.txt"])
        #expect(file.isDirty)
    }

    /// Same size, and the date put back: only the content tells
    @Test func sameSizeAndDateWithOtherContentIsAConflict() throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "base\n")
        let date = try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)
        var (file, _) = open(url)
        file.textEdited()
        let handle = try FileHandle(forWritingTo: url)
        try handle.write(contentsOf: Data("BASE\n".utf8))
        try handle.close()
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        #expect(isConflict(saveError(&file, "mine\n")))
        #expect(try dir.read("a.txt") == "BASE\n")
    }

    @Test func touchedOrIdenticallyRewrittenFileIsNotAConflict() throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "base\n")
        var (file, _) = open(url)
        file.textEdited()
        try touch(url)
        try Data("base\n".utf8).write(to: url, options: .atomic) // a new inode with the same content
        #expect(saveError(&file, "mine\n") == nil)
        #expect(try dir.read("a.txt") == "mine\n")
    }

    @Test func conflictIsJudgedOnTheLinkTarget() throws {
        let dir = try TempDir()
        try dir.file("target.txt", "base\n")
        let link = try dir.link("link.txt", to: "target.txt")
        var (file, _) = open(link)
        file.textEdited()
        try Data("theirs\n".utf8).write(to: dir.path("target.txt"))
        let theirs = try #require(found(saveError(&file, "mine\n")))
        #expect(saveError(&file, "mine\n", overwriting: theirs) == nil)
        #expect(try dir.read("target.txt") == "mine\n")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == "target.txt")
    }

    @Test func deletedFileIsCreatedAgainWithItsPermissions() throws {
        let dir = try TempDir()
        let url = try dir.file("private.txt", "secret\n", mode: 0o600)
        var (file, text) = open(url)
        try FileManager.default.removeItem(at: url)
        #expect(file.checkDisk() == .unchanged)
        #expect(file.deletedOnDisk)
        // Nothing was edited, but the file is gone: saving writes it
        #expect(try file.save(text: text) == .saved)
        #expect(try dir.read("private.txt") == "secret\n")
        #expect(try dir.mode("private.txt") == 0o600)
        #expect(!file.deletedOnDisk)
    }

    // MARK: - Changes on disk

    @Test func uneditedDocumentIsReloaded() throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "one\n")
        var (file, _) = open(url)
        #expect(file.checkDisk() == .unchanged)
        try Data("two\r\n".utf8).write(to: url)
        #expect(file.checkDisk() == .reloaded("two\n"))
        #expect(file.lineEnding == .crlf)
        #expect(!file.isDirty)
        #expect(!file.changedOnDisk)
    }

    @Test func editedDocumentGetsTheBannerAndKeepsItsEdits() throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "base\n")
        var (file, text) = open(url)
        file.textEdited()
        try Data("theirs\n".utf8).write(to: url)
        #expect(file.checkDisk() == .unchanged)
        #expect(file.changedOnDisk)
        // Putting the text back does not make it saved while the disk holds something else
        file.textReturnedToSaved()
        #expect(file.isDirty)
        #expect(isConflict(saveError(&file, text)))
        #expect(try dir.read("a.txt") == "theirs\n")
        // The outside change is reverted: the banner goes away and nothing is unsaved
        try Data("base\n".utf8).write(to: url)
        #expect(file.checkDisk() == .unchanged)
        #expect(!file.changedOnDisk)
        #expect(!file.isDirty)
    }

    @Test func touchDoesNotReloadOrRaiseTheBanner() throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "base\n")
        var (file, _) = open(url)
        file.textEdited()
        try touch(url)
        #expect(file.checkDisk() == .unchanged)
        #expect(!file.changedOnDisk)
    }

    @Test func keptEditsStayUnsavedUntilWritten() throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "base\n")
        var (file, text) = open(url)
        file.textEdited()
        try Data("theirs\n".utf8).write(to: url)
        _ = file.checkDisk()
        file.keepMine()
        #expect(!file.changedOnDisk)
        file.textReturnedToSaved()
        #expect(file.isDirty)
        // The kept version is the base now: saving overwrites it without asking
        #expect(try file.save(text: text) == .saved)
        #expect(try dir.read("a.txt") == "base\n")
        #expect(!file.isDirty)
    }

    @Test func changeAfterKeepingIsAConflictAgain() throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "base\n")
        var (file, _) = open(url)
        file.textEdited()
        try Data("theirs\n".utf8).write(to: url)
        _ = file.checkDisk()
        file.keepMine()
        try Data("theirs again\n".utf8).write(to: url)
        #expect(isConflict(saveError(&file, "mine\n")))
    }

    @Test func editsAreNotReplacedByContentThatIsNotText() throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "base\n")
        var (file, _) = open(url)
        file.textEdited()
        try Data([0x00, 0x01, 0x02, 0x03, 0x04]).write(to: url)
        #expect(file.load() == nil)
        #expect(file.content == .text)
        #expect(file.isDirty)
        // An unedited document does follow the disk
        var (clean, _) = open(try dir.file("b.txt", "base\n"))
        try Data([0x00, 0x01]).write(to: dir.path("b.txt"))
        #expect(clean.checkDisk() == .reloaded(""))
        #expect(clean.content == .binary)
    }

    @Test func reopeningWithAnotherEncodingReadsTheSameBytes() throws {
        let dir = try TempDir()
        let bytes = try #require("日本語".data(using: .shiftJIS))
        let url = try dir.file("a.txt", bytes)
        var file = DocumentFile(url: url)
        #expect(file.load(forcing: .latin1) != "日本語")
        #expect(file.encoding == .latin1)
        #expect(file.load(forcing: .shiftJIS) == "日本語")
        #expect(file.encoding == .shiftJIS)
        #expect(!file.isDirty)
        // An encoding that cannot decode the bytes falls back to detection
        #expect(file.load(forcing: .utf8) == "日本語")
        #expect(file.encoding == .shiftJIS)
    }

    /// There is nothing to read again, and the text is all there is
    @Test func reopeningAFileThatIsGoneKeepsTheText() throws {
        let dir = try TempDir(), url = try dir.file("a.txt", "base\n")
        var (file, _) = open(url)
        try FileManager.default.removeItem(at: url)
        #expect(file.checkDisk() == .unchanged && file.deletedOnDisk)
        #expect(file.load(forcing: .shiftJIS) == nil)
        #expect(file.content == .text && file.deletedOnDisk && !file.isDirty)
        // A tab that is opened without its file says so
        #expect(open(url).0.content == .unreadable)
    }

    /// Any bytes are text in some encoding. While a text is to be saved, only what passes for text by itself takes its
    /// place when the user wants the file read as another encoding.
    @Test func reopeningATextThatIsToBeSavedTakesNoBinaryForText() throws {
        let dir = try TempDir(), url = try dir.file("a.txt", "base\n")
        func waiting() throws -> DocumentFile {
            try Data("base\n".utf8).write(to: url)
            var (file, _) = open(url)
            file.textEdited()
            file.saveWasAskedFor("xbase\n")
            #expect(file.hasNothingToSave("base\n") && !file.isDirty)
            return file
        }
        for encoding in [TextEncoding.utf8, .latin1, .utf16LE] {
            var file = try waiting()
            try Data([0, 1, 2, 0]).write(to: url)
            #expect(file.load(forcing: encoding) == nil)
            #expect(file.isDirty && file.content == .text && file.encoding == .utf8)
        }
        // Read again as it was, which is the user's later word: the text is not kept any longer
        var kept = try waiting()
        kept.keepForSwitch()
        #expect(kept.isSaveOpen && kept.load(forcing: .latin1) == "base\n" && !kept.isSaveOpen)
        // As it was, or another text: read as the user wants it
        var same = try waiting(), other = same
        #expect(same.load(forcing: .latin1) == "base\n" && same.encoding == .latin1 && !same.isDirty)
        try Data("other\n".utf8).write(to: url)
        #expect(other.load(forcing: .latin1) == "other\n" && other.encoding == .latin1 && !other.isDirty)
        // Nothing is to be saved: the user can look at a binary file as text
        var (file, _) = open(url)
        try Data([0, 1, 2, 0]).write(to: url)
        #expect(file.load(forcing: .latin1) == "\0\u{1}\u{2}\0")
    }

    // MARK: - A save that was asked for

    /// What can happen to a file and its text
    fileprivate enum Step: CaseIterable, Sendable {
        case edit, delete, bringBack, replace, makeBinary, notice, reopen, savedAgain, waitedSave, declinedSave
    }

    /// The user edits a text and asks to save it, and the save has to wait. That is one beginning; in others the edit is
    /// taken back, and saved again, or the file goes. Whatever comes after that, in every order of three steps: once the
    /// file was seen to be gone while the save could still be made, the text is not replaced, and it is asked about until
    /// the disk holds it. (Reviews found one order after another in which it was lost.)
    @Test(arguments: [[], [.edit], [.edit, .savedAgain], [.delete]] as [[Step]])
    fileprivate func aTextThatIsToBeSavedIsNotLostInAnyOrder(after beginning: [Step]) throws {
        let dir = try TempDir(), steps = Step.allCases, count = steps.count
        for number in 0..<(count * count * count) {
            let order = [steps[number / count / count], steps[number / count % count], steps[number % count]]
            // The same twice in a row is the same as once, but for an edit, which is taken back then
            if zip(order, order.dropFirst()).contains(where: { $0 == $1 && $0 != .edit }) { continue }
            let problem = try Self.problem(in: beginning + order, at: dir.path("a.txt"))
            #expect(problem == nil, "\((beginning + order).map { "\($0)" }.joined(separator: ", "))")
        }
    }

    /// nil when the text came through
    private static func problem(in order: [Step], at url: URL) throws -> String? {
        let files = FileManager.default
        try? files.removeItem(at: url)
        try Data("main\n".utf8).write(to: url)
        var file = DocumentFile(url: url), saved = file.load() ?? ""
        var text = "x" + saved
        file.textEdited()
        file.saveWasAskedFor(text)
        /// The save can still be made; the file was seen to be gone since it was asked for
        var isOpen = true, isLost = false
        func holdsText() -> Bool { (try? Data(contentsOf: url)) == Data(text.utf8) }
        /// Without the user saying which encoding it is
        func holdsSomeText() -> Bool { (try? Data(contentsOf: url)).map { !$0.contains(0) } ?? false }
        func look() { if isOpen, DiskStamp(url) == nil { isLost = true } }
        /// The tab shows what was read. A problem when that was not to be: the text is nowhere else, or still to be saved
        /// and there is no other text. (Without a save to come the tab follows the disk to what is no text, too.)
        func follow(_ new: String) -> String? {
            guard !isLost, text == saved else { return "the text was replaced" }
            guard !isOpen || holdsSomeText() else { return "what is no text took the place of the text" }
            (text, saved, isOpen) = (new, new, false)
            return nil
        }

        for step in order {
            switch step {
            case .edit:
                text = text == saved ? "x" + saved : saved
                file.textEdited()
                _ = file.hasNothingToSave(text)
                look()
            case .delete: try? files.removeItem(at: url)
            case .bringBack, .replace:
                try? files.removeItem(at: url)
                try Data((step == .replace ? "another\n" : saved).utf8).write(to: url)
            case .makeBinary: // Latin-1 and UTF-8 would take it for text
                try? files.removeItem(at: url)
                try Data([0, 1, 2, 0]).write(to: url)
            case .reopen: // as another encoding. With edits the file is not even read (`Document.reopen`).
                guard !file.isDirty else { continue }
                if let new = file.load(forcing: .latin1), let problem = follow(new) { return problem }
                look()
            case .savedAgain: // while git still runs. With something to write it goes on waiting.
                if file.isSaveOpen, file.hasNothingToSave(text) {
                    guard holdsText() || !isLost && text == saved else { return "a save said it was made" }
                    file.keepForSwitch()
                    isLost = false
                }
                look()
            case .notice, .waitedSave, .declinedSave:
                if step != .declinedSave, case .reloaded(let new) = file.checkDisk(), let problem = follow(new) { return problem }
                look()
                guard step != .notice, isOpen || step == .declinedSave else { continue }
                let isFollowing = !isLost && text == saved
                do {
                    try file.save(text: text, creation: step == .waitedSave ? .never : .anywhere)
                    guard holdsText() || isFollowing else { return "a save said it was made" }
                    saved = text
                    isLost = false
                } catch {
                    file.askedSaveHasEnded()
                    if DiskStamp(url) == nil { isLost = true }
                }
                isOpen = false
            }
            guard file.content == .text else { return nil }
        }
        look()
        let isAskedAbout = (file.isDirty || file.isSaveOpen) && !file.hasNothingToSave(text)
        return (isLost || text != saved) && !holdsText() && !isAskedAbout ? "nobody was asked" : nil
    }
}
