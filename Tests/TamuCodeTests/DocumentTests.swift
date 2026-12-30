import AppKit
import Testing
import TamuCore
@testable import TamuCode

extension DocumentEnvironment {
    /// Waits for nothing and finds nothing: for tests that are not about highlighting or change markers
    static let quiet = DocumentEnvironment(sleep: { _ in }, tokenize: { _, _ in [] },
                                           indexContent: { _, _ in .absent }, markers: { _, _ in [] },
                                           preview: { text, kind in PreviewContent.make(from: text, kind: kind) })
}

@MainActor
@Suite struct DocumentTests {
    private func open(_ url: URL, _ environment: DocumentEnvironment = .quiet) -> Document {
        var access = FileAccess()
        return Document(location: access.open(url), environment: environment)
    }

    private func type(_ text: String, into document: Document, at location: Int = 0) {
        document.storage.replaceCharacters(in: NSRange(location: location, length: 0), with: text)
    }

    @Test func loadingIsNotAnEditAndTypingIs() throws {
        let dir = try TempDir()
        let document = open(try dir.file("a.swift", "let a = 1\r\n"))
        #expect(document.storage.string == "let a = 1\n")
        #expect(document.language.name == "Swift")
        #expect(document.lineEnding == .crlf)
        #expect(!document.isDirty)
        let version = document.editVersion

        type("// ", into: document)
        #expect(document.isDirty)
        #expect(document.editVersion == version + 1)
    }

    @Test func attributeOnlyChangesAreNotEdits() throws {
        let dir = try TempDir()
        let document = open(try dir.file("a.txt", "text\n"))
        document.storage.addAttribute(.foregroundColor, value: NSColor.red, range: NSRange(location: 0, length: 4))
        #expect(!document.isDirty)
    }

    @Test func savesWhatTheStorageHolds() throws {
        let dir = try TempDir()
        let document = open(try dir.file("a.txt", "one\r\n"))
        type("zero\n", into: document)
        #expect(try document.save() == .saved)
        #expect(try dir.read("a.txt") == "zero\r\none\r\n")
        #expect(!document.isDirty)
        #expect(try document.save() == .unchanged)
    }

    @Test func outsideChangeReloadsAnUneditedDocument() throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "one\n")
        let document = open(url)
        var reloads = 0
        document.onReloaded = { reloads += 1 }
        try Data("two\n".utf8).write(to: url)
        document.checkDisk()
        #expect(document.storage.string == "two\n")
        #expect(!document.isDirty)
        #expect(reloads == 1)
    }

    @Test func outsideChangeKeepsTheEditsOfAnEditedDocument() throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "one\n")
        let document = open(url)
        type("mine ", into: document)
        try Data("theirs\n".utf8).write(to: url)
        document.checkDisk()
        #expect(document.storage.string == "mine one\n")
        #expect(document.changedOnDisk)
        #expect(throws: DocumentFile.SaveError.self) { try document.save() }
        #expect(try dir.read("a.txt") == "theirs\n")

        #expect(document.reloadFromDisk())
        #expect(document.storage.string == "theirs\n")
        #expect(!document.isDirty)
        #expect(!document.changedOnDisk)
    }

    @Test func reopeningWithAnotherEncodingIsRefusedWhileEdited() throws {
        let dir = try TempDir()
        let bytes = try #require("日本語".data(using: .shiftJIS))
        let document = open(try dir.file("a.txt", bytes))
        #expect(document.encoding == .shiftJIS)
        document.reopen(with: .latin1)
        #expect(document.encoding == .latin1)
        type("x", into: document)
        document.reopen(with: .shiftJIS)
        #expect(document.encoding == .latin1)
    }

    // MARK: - What is derived from the text

    @Test func lineIndexFollowsEditsAndIsRebuiltOnReload() throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "one\ntwo\n")
        let document = open(url)
        #expect(document.lineIndex.starts == [0, 4, 8])
        type("zero\n", into: document)
        document.storage.replaceCharacters(in: NSRange(location: 6, length: 5), with: "")
        #expect(document.lineIndex == LineIndex(document.storage.mutableString))
        document.updateCursor(document.storage.length)
        #expect(document.cursorLine == document.lineIndex.count)

        // Loading replaces the text without going through the edit path: the index must not stay behind
        #expect(document.reloadFromDisk())
        #expect(document.lineIndex.starts == [0, 4, 8])
        document.updateCursor(5)
        #expect(document.cursorLine == 2)
        #expect(document.cursorColumn == 2)
    }

    /// An undo recorded against the old text would write into the wrong place of the reloaded one
    @Test func undoHistoryIsDroppedWhenTheTextIsReplacedFromDisk() throws {
        final class Target {}
        let dir = try TempDir()
        let url = try dir.file("a.txt", "one\n")
        let document = open(url)
        let target = Target()
        document.undoManager.registerUndo(withTarget: target) { _ in }
        #expect(document.undoManager.canUndo)
        try Data("two\n".utf8).write(to: url)
        document.checkDisk()
        #expect(!document.undoManager.canUndo)
    }

    @Test func indentationIsGuessedFromTheText() throws {
        let dir = try TempDir()
        #expect(open(try dir.file("a.swift", "a\n  b\n  c\n")).indentUnit == "  ")
        #expect(open(try dir.file("b.swift", "a\n\tb\n")).indentUnit == "\t")
    }

    // MARK: - Highlighting

    private func gatedLexing(_ gate: Gate<[Token]>) -> DocumentEnvironment {
        var environment = DocumentEnvironment.quiet
        environment.tokenize = { _, _ in await gate.wait() }
        return environment
    }

    /// Token offsets belong to the text they were computed from
    @Test func tokensForAnOlderTextAreDropped() async throws {
        let dir = try TempDir()
        let gate = Gate<[Token]>()
        let document = open(try dir.file("a.swift", "let a = 1\n"), gatedLexing(gate))
        var notified = 0
        document.onTokensChanged = { notified += 1 }
        try await drain { gate.arrivals == 1 } // the first lexing, started by loading
        type("/* c */ ", into: document)
        try await drain { gate.arrivals == 2 }
        let stale = Lexer.tokenize("let a = 1\n", language: document.language)
        let fresh = Lexer.tokenize(document.storage.string, language: document.language)
        gate.release(0, stale)
        await drain()
        #expect(document.tokensVersion == 0)
        #expect(notified == 0)
        gate.release(1, fresh)
        try await drain { document.tokensVersion == 1 }
        #expect(document.tokens == fresh)
        #expect(notified == 1)
        #expect(document.isInStringOrComment(1))
        #expect(!document.isInStringOrComment(9))
    }

    /// Undoing back to the saved text makes the document saved again, without waiting for a save
    @Test func textPutBackToTheSavedOneIsNoLongerUnsaved() async throws {
        let dir = try TempDir()
        let gate = Gate<[Token]>()
        let document = open(try dir.file("a.swift", "let a = 1\n"), gatedLexing(gate))
        try await drain { gate.arrivals == 1 } // the lexing started by loading
        type("x", into: document)
        document.storage.replaceCharacters(in: NSRange(location: 0, length: 1), with: "")
        #expect(document.isDirty)
        // The lexing for "x" was replaced before it started; only the one for the final text arrives
        try await drain { gate.arrivals == 2 }
        gate.release(1, [])
        try await drain { document.tokensVersion == 1 }
        #expect(!document.isDirty)
        // Several edits that end at the saved text again, then one that does not
        document.storage.replaceCharacters(in: NSRange(location: 4, length: 1), with: "\u{E9}")
        document.storage.replaceCharacters(in: NSRange(location: 4, length: 1), with: "a")
        document.storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "e\u{301}")
        document.storage.replaceCharacters(in: NSRange(location: 0, length: 2), with: "")
        try await drain { gate.arrivals == 3 }
        gate.release(2, [])
        try await drain { document.tokensVersion == 2 }
        #expect(!document.isDirty)
        document.storage.replaceCharacters(in: NSRange(location: 4, length: 1), with: "a\u{301}")
        try await drain { gate.arrivals == 4 }
        gate.release(3, [])
        try await drain { document.tokensVersion == 3 }
        #expect(document.isDirty)
    }

    @Test func plainTextIsNotLexed() async throws {
        let dir = try TempDir()
        let gate = Gate<[Token]>()
        let document = open(try dir.file("notes.txt", "plain\n"), gatedLexing(gate))
        try await drain { document.tokensVersion == 1 }
        #expect(gate.arrivals == 0)
        #expect(document.tokens.isEmpty)
    }

    // MARK: - Change markers

    private final class Lookups: @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [GitDiff.IndexLookup]
        private var asked = 0

        init(_ answers: [GitDiff.IndexLookup]) { self.answers = answers }

        var count: Int { lock.withLock { asked } }

        /// Hands out the answers in order; the last one repeats
        func next() -> GitDiff.IndexLookup {
            lock.withLock {
                asked += 1
                return answers.count > 1 ? answers.removeFirst() : answers[0]
            }
        }
    }

    private func diffing(_ lookups: Lookups) -> DocumentEnvironment {
        var environment = DocumentEnvironment.quiet
        environment.indexContent = { _, _ in lookups.next() }
        environment.markers = { base, current in
            base == current ? [] : [DiffMarker(kind: .modified, line: 0, count: 1)]
        }
        return environment
    }

    @Test func markersCompareTheTextWithTheIndexVersion() async throws {
        let dir = try TempDir()
        let lookups = Lookups([.content("one\n")])
        let document = open(try dir.file("a.txt", "one\n"), diffing(lookups))
        var notified = 0
        document.onDiffChanged = { notified += 1 }
        try await drain { lookups.count == 1 }
        await drain()
        #expect(document.diffMarkers.isEmpty)
        type("x", into: document)
        try await drain { notified == 1 }
        #expect(document.diffMarkers == [DiffMarker(kind: .modified, line: 0, count: 1)])
        // The index version is asked for once and then kept
        #expect(lookups.count == 1)
        document.scheduleDiff(reloadBase: true, delay: .zero)
        try await drain { lookups.count == 2 }
    }

    /// A lookup that failed is not remembered as "not tracked": the next occasion asks again
    @Test func failedIndexLookupIsAskedAgain() async throws {
        let dir = try TempDir()
        let lookups = Lookups([.failed, .content("one\n")])
        let document = open(try dir.file("a.txt", "one\n"), diffing(lookups))
        try await drain { lookups.count == 1 }
        await drain()
        type("x", into: document)
        try await drain { lookups.count == 2 }
        try await drain { !document.diffMarkers.isEmpty }
        type("y", into: document)
        await drain()
        #expect(lookups.count == 2)
    }

    /// What was being read when the index changed is about the old index. Behind another tab, the document
    /// drops it and asks again when it comes to the front, with the edits made until then.
    @Test func aDocumentBehindAsksAboutTheIndexWhenItComesToTheFront() async throws {
        let dir = try TempDir()
        let answers = Gate<GitDiff.IndexLookup>()
        var environment = diffing(Lookups([.absent]))
        environment.indexContent = { _, _ in await answers.wait() }
        let document = open(try dir.file("a.txt", "one\n"), environment)
        try await drain { answers.arrivals == 1 }
        document.indexChanged(inFront: false, delay: .zero)
        answers.release(0, .content("old\n"))
        await drain()
        #expect(document.diffMarkers.isEmpty)
        #expect(answers.arrivals == 1)

        document.cameToFront()
        try await drain { answers.arrivals == 2 }
        answers.release(1, .content("new\n"))
        try await drain { !document.diffMarkers.isEmpty }
        document.cameToFront()
        await drain()
        #expect(answers.arrivals == 2)
    }

    /// git gave no answer when the document came to the front: the markers are still those from before the
    /// change of the index, so the next time it comes there git is asked again
    @Test func anIndexLookupThatFailedInFrontIsMadeAgainTheNextTime() async throws {
        let dir = try TempDir()
        let answers = Gate<GitDiff.IndexLookup>()
        var environment = diffing(Lookups([.absent]))
        environment.indexContent = { _, _ in await answers.wait() }
        let document = open(try dir.file("a.txt", "one\n"), environment)
        try await drain { answers.arrivals == 1 }
        answers.release(0, .content("old\n"))
        try await drain { !document.diffMarkers.isEmpty }

        document.indexChanged(inFront: false, delay: .zero)
        document.cameToFront()
        try await drain { answers.arrivals == 2 }
        // Not while the answer is on its way
        document.cameToFront()
        await drain()
        #expect(answers.arrivals == 2)
        answers.release(1, .failed)
        await drain()
        #expect(!document.diffMarkers.isEmpty)
        document.cameToFront()
        try await drain { answers.arrivals == 3 }
        answers.release(2, .content("one\n"))
        try await drain { document.diffMarkers.isEmpty }
        document.cameToFront()
        await drain()
        #expect(answers.arrivals == 3)
    }

    /// Going back and forth between tabs is quicker than git. What was asked is still on its way then, and is
    /// not asked again at every turn.
    @Test func comingBackBeforeGitHasAnsweredDoesNotAskAgain() async throws {
        let dir = try TempDir()
        let answers = Gate<GitDiff.IndexLookup>()
        var environment = diffing(Lookups([.absent]))
        environment.indexContent = { _, _ in await answers.wait() }
        let document = open(try dir.file("a.txt", "one\n"), environment)
        try await drain { answers.arrivals == 1 }
        document.cameToFront()
        document.cameToFront()
        await drain()
        #expect(answers.arrivals == 1)

        // The index changed meanwhile: that is asked once, however often the tab comes to the front
        document.indexChanged(inFront: false, delay: .zero)
        document.cameToFront()
        try await drain { answers.arrivals == 2 }
        document.cameToFront()
        await drain()
        #expect(answers.arrivals == 2)
        answers.release(1, .content("new\n"))
        try await drain { !document.diffMarkers.isEmpty }
    }

    /// With an image in front, the editor goes on holding the document it showed, and wants its blame. A commit
    /// made meanwhile changes who changed the lines.
    @Test func theBlameIsAskedForAgainWhenTheIndexChangedBehindAnotherTab() async throws {
        let dir = try TempDir()
        let asks = Gate<Blame?>()
        var environment = DocumentEnvironment.quiet
        environment.blame = { _ in await asks.wait() }
        let document = open(try dir.file("a.txt", "one\ntwo\nthree\n"), environment)
        await drain()
        document.setBlameWanted(true)
        try await drain { asks.arrivals == 1 }
        asks.release(0, Self.answer)
        try await drain { document.blameCommit(ofLine: 0) != nil }

        document.indexChanged(inFront: false, delay: .zero)
        await drain()
        #expect(asks.arrivals == 1)
        document.cameToFront()
        try await drain { asks.arrivals == 2 }
        asks.release(1, nil)
        try await drain { document.blameCommit(ofLine: 0) == nil }
        document.cameToFront()
        await drain()
        #expect(asks.arrivals == 2)
    }

    /// Every tab in the tab bar follows the state of its file, and a change to one file has every document
    /// checked: those that did not change must not say they did
    @Test func checkingAFileThatDidNotChangeTellsNobody() throws {
        let dir = try TempDir()
        let url = try dir.file("a.txt", "one\n")
        let document = open(url)
        final class Told: @unchecked Sendable { var count = 0 }
        let told = Told()
        withObservationTracking { _ = document.isDirty } onChange: { told.count += 1 }
        document.checkDisk()
        #expect(told.count == 0)
        try FileManager.default.removeItem(at: url)
        document.checkDisk()
        #expect(told.count == 1)
        #expect(document.deletedOnDisk)
        // Back with the same content, though as another file: the notice goes
        try dir.file("a.txt", "one\n")
        document.checkDisk()
        #expect(!document.deletedOnDisk)
        #expect(!document.isDirty)
    }

    @Test func untrackedFileIsRememberedAsSuch() async throws {
        let dir = try TempDir()
        let lookups = Lookups([.absent])
        let document = open(try dir.file("a.txt", "one\n"), diffing(lookups))
        try await drain { lookups.count == 1 }
        type("x", into: document)
        await drain()
        #expect(lookups.count == 1)
        #expect(document.diffMarkers.isEmpty)
    }

    /// One answer of git for a file of three lines: the first two from one commit, the third from another
    private static let answer = Blame(commits: [
        Blame.Commit(hash: String(repeating: "a", count: 40), author: "Ann", date: Date(timeIntervalSince1970: 0), summary: "first"),
        Blame.Commit(hash: String(repeating: "0", count: 40), author: "Not Committed Yet", date: Date(), summary: ""),
    ], lines: [0, 0, 1])

    /// The note on the current line is the user's setting: while it is off, git is never asked
    @Test func gitIsAskedWhoChangedTheLinesOnlyWhileThatIsWanted() async throws {
        let dir = try TempDir()
        let asks = Gate<Blame?>()
        var environment = DocumentEnvironment.quiet
        environment.blame = { _ in await asks.wait() }
        let document = open(try dir.file("a.txt", "one\ntwo\nthree\n"), environment)
        var told = 0
        document.onBlameChanged = { told += 1 }
        await drain()
        #expect(asks.arrivals == 0)
        #expect(document.blameCommit(ofLine: 0) == nil)

        document.setBlameWanted(true)
        document.setBlameWanted(true)
        try await drain { asks.arrivals == 1 }
        asks.release(0, Self.answer)
        try await drain { told == 1 }
        #expect(document.blameCommit(ofLine: 0)?.author == "Ann")
        #expect(document.blameCommit(ofLine: 2)?.isUncommitted == true)
        #expect(document.blameCommit(ofLine: 3) == nil)

        // Turned off: what was read is dropped, and nothing more is asked, whatever happens to the file
        document.setBlameWanted(false)
        #expect(told == 2)
        #expect(document.blameCommit(ofLine: 0) == nil)
        try document.save()
        document.scheduleDiff(reloadBase: true, delay: .zero)
        await drain()
        #expect(asks.arrivals == 1)
    }

    /// git answered for the file on disk. With unsaved edits the lines of the text are other lines: no name
    /// rather than a wrong one, until the text is saved and asked about again.
    @Test func noNameIsGivenWhileTheTextHasUnsavedEdits() async throws {
        let dir = try TempDir()
        let asks = Gate<Blame?>()
        var environment = DocumentEnvironment.quiet
        environment.blame = { _ in await asks.wait() }
        let document = open(try dir.file("a.txt", "one\ntwo\nthree\n"), environment)
        document.setBlameWanted(true)
        try await drain { asks.arrivals == 1 }
        asks.release(0, Self.answer)
        try await drain { document.blameCommit(ofLine: 1) != nil }

        type("zero\n", into: document)
        #expect(document.blameCommit(ofLine: 1) == nil)
        #expect(document.blameCommit(ofLine: 0) == nil)

        // Saving asks again; so does a change of the repository or of the file on disk
        try document.save()
        // What git said was about the file before the save: no name until it has answered again
        #expect(document.blameCommit(ofLine: 1) == nil)
        try await drain { asks.arrivals == 2 }
        asks.release(1, Blame(commits: Self.answer.commits, lines: [1, 0, 0, 1]))
        try await drain { document.blameCommit(ofLine: 0)?.isUncommitted == true }
        #expect(document.blameCommit(ofLine: 1)?.author == "Ann")
        document.scheduleDiff(reloadBase: true, delay: .zero)
        try await drain { asks.arrivals == 3 }
        // No answer (not tracked any more): nothing is shown
        asks.release(2, nil)
        try await drain { document.blameCommit(ofLine: 1) == nil }
    }

    /// An answer that arrives after the note was turned off, or after a newer question, is not used
    @Test func aLateAnswerAboutTheLinesIsDropped() async throws {
        let dir = try TempDir()
        let asks = Gate<Blame?>()
        var environment = DocumentEnvironment.quiet
        environment.blame = { _ in await asks.wait() }
        let document = open(try dir.file("a.txt", "one\ntwo\nthree\n"), environment)
        document.setBlameWanted(true)
        try await drain { asks.arrivals == 1 }
        document.scheduleBlame()
        try await drain { asks.arrivals == 2 }
        asks.release(0, Self.answer)
        await drain()
        #expect(document.blameCommit(ofLine: 0) == nil)
        document.setBlameWanted(false)
        asks.release(1, Self.answer)
        await drain()
        #expect(document.blameCommit(ofLine: 0) == nil)
    }

    @Test func theNoteSaysWhoWhenAndWithWhatCommit() {
        let now = Date(timeIntervalSince1970: 1_000_000_000)
        let commit = Blame.Commit(hash: String(repeating: "a", count: 40), author: "Ann",
                                  date: now.addingTimeInterval(-3 * 86_400), summary: "fix: the parser")
        #expect(BlameNote.text(for: commit, in: .en, now: now) == "Ann, 3 days ago • fix: the parser")
        // The system writes the time in the app's language (its spacing is the system's own)
        let japanese = BlameNote.text(for: commit, in: .ja, now: now)
        #expect(japanese.hasPrefix("Ann, 3") && japanese.contains("日前") && japanese.hasSuffix(" • fix: the parser"), "\(japanese)")
        let bare = Blame.Commit(hash: commit.hash, author: "Ann", date: now.addingTimeInterval(-7200), summary: "")
        #expect(BlameNote.text(for: bare, in: .en, now: now) == "Ann, 2 hours ago")
        let pending = Blame.Commit(hash: String(repeating: "0", count: 40), author: "Not Committed Yet", date: now, summary: "x")
        #expect(BlameNote.text(for: pending, in: .en, now: now) == "Not committed yet")
        #expect(BlameNote.text(for: pending, in: .ja, now: now) == "未コミット")
    }
}
