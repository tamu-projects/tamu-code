import Foundation

/// A document's relation to its file: how the file is read and written, which version on disk the text in memory
/// is based on, and whether there is anything unsaved. The text being edited lives in the editor's text storage;
/// this type is handed the text when it needs it, so it works (and is tested) without AppKit.
///
/// The rules here are the ones listed under "Save and document" in docs/hardening-scope.md.
package struct DocumentFile {
    package enum Content: Sendable, Equatable { case text, binary, tooLarge, unreadable }

    /// Files larger than this are not opened as text
    package static let maxFileSize = 20 * 1024 * 1024

    package let url: URL
    package private(set) var content = Content.text
    package var encoding = TextEncoding.utf8
    package var lineEnding = LineEnding.lf
    /// The file on disk differs from the base version while there are unsaved edits (shown as a banner)
    package private(set) var changedOnDisk = false
    package private(set) var deletedOnDisk = false

    /// The form the file had when it was last loaded or saved (putting it back clears the unsaved state)
    private var savedEncoding = TextEncoding.utf8
    private var savedLineEnding = LineEnding.lf
    /// The text when it was last loaded or saved
    private var savedText = ""
    package private(set) var textDirty = false
    /// The user chose to keep the edits over an outside change. The disk holds something else until it is written.
    private var keptMine = false
    /// A save that the user has asked for and that has not been made
    private enum AskedSave {
        case none
        /// It can still be made (it waits), and the file is there: a text without edits is on disk, and follows it
        case open
        /// The file was found to be gone since it was asked for. The text is nowhere else then, though it may have no
        /// edits: it counts as unsaved until a save is made or it is replaced on purpose, whatever comes to be in the
        /// file's place.
        case lost
    }
    private var askedSave = AskedSave.none
    /// When the text was to be saved the disk held it, but git was at work and can still change the file. That save is
    /// over: this keeps the text, and writes nothing.
    private var isKeptForSwitch = false
    /// The base version: what was on disk when the file was loaded, saved or kept
    private var baseStamp: DiskStamp?
    private var baseDigest: Data?
    /// The permission bits last seen on disk, to recreate a document that was deleted while open
    private var lastMode: mode_t?

    package init(url: URL) { self.url = url }

    /// The text in memory is not what the disk holds. While the disk is known to differ from the base version
    /// (the banner is up, or the edits were kept), the document stays unsaved even when the text is put back to
    /// the saved one: treating it as unchanged would report a successful save without writing anything. So it does
    /// when it was to be saved and its file is gone.
    package var isDirty: Bool { askedSave == .lost || isEdited }
    private var isEdited: Bool { !isAsSaved || changedOnDisk || keptMine }
    /// The text, its encoding and its line ending are those that were loaded or saved, as far as was looked at
    package var isAsSaved: Bool { !textDirty && encoding == savedEncoding && lineEnding == savedLineEnding }

    /// The user asks to save the text, now or when that can be done
    package mutating func saveWasAskedFor(_ text: String) {
        guard !hasNothingToSave(text) else { return }
        if askedSave == .none { askedSave = .open }
        if deletedOnDisk || DiskStamp(url) == nil { askedSave = .lost }
    }

    /// The save was not made and will not be: the user declined, or it failed. With the file there, its edits are all
    /// there is to say about the text.
    package mutating func askedSaveHasEnded() {
        if askedSave == .open { askedSave = DiskStamp(url) == nil ? .lost : .none }
    }

    /// There is nothing to write for the save, as the disk holds the text, but git can still change that
    package mutating func keepForSwitch() {
        diskHoldsText()
        isKeptForSwitch = true
    }

    /// git has ended, and what became of the file was looked at (`checkDisk`)
    package mutating func switchHasEnded() { isKeptForSwitch = false }

    /// Without edits the text can still be one that has to be asked about: `hasNothingToSave` finds that out
    package var isSaveOpen: Bool { askedSave != .none || isKeptForSwitch }

    /// The file was found to be gone, or no text any more
    private mutating func fileWasLost() {
        if isSaveOpen { askedSave = .lost }
    }

    /// A save found nothing to write. The file may have been gone, and is back as it was then.
    private mutating func diskHoldsText() {
        askedSave = .none
        isKeptForSwitch = false
        if deletedOnDisk {
            deletedOnDisk = false
            baseStamp = DiskStamp(url)
        }
    }

    /// Every change of the characters calls this (typing, IME marked text, undo, replace)
    package mutating func textEdited() { textDirty = true }

    /// Whether the text is the saved one. Compared by UTF-16 code units: `==` on String is canonical equivalence,
    /// so an edit from `é` to `e` plus a combining accent would count as no change and be lost on close.
    /// The lengths are compared first: most edits change the length, and going through the text up to the
    /// edit took 14 ms near the end of 2 MB, on the main thread, at every pause in typing.
    package func isSavedText(_ text: String) -> Bool {
        text.utf16.count == savedText.utf16.count && text.utf16.elementsEqual(savedText.utf16)
    }

    /// The editor found the text back at the saved one (after an undo)
    package mutating func textReturnedToSaved() { textDirty = false }

    // MARK: - Loading

    private enum ReadResult { case text(String, TextEncoding, LineEnding), other(Content) }

    /// Reads and interprets the file without changing any state
    private func read(forcing forced: TextEncoding?) -> (result: ReadResult, stamp: DiskStamp?, digest: Data?) {
        let stamp = DiskStamp(url)
        guard (stamp?.size ?? 0) <= Self.maxFileSize else { return (.other(.tooLarge), stamp, nil) }
        guard let data = try? Data(contentsOf: url) else { return (.other(.unreadable), stamp, nil) }
        let digest = FileDigest.sha256(data), detected = TextEncoding.detect(data)
        // Any bytes are text in some encoding. A text that is to be saved gives way only to what passes for text by
        // itself, however the file comes to be read: `load` keeps it when this is something else.
        if isSaveOpen, digest != baseDigest, case .binary = detected { return (.other(.binary), stamp, digest) }
        if let forced, let s = forced.decode(data) {
            return (.text(LineEnding.normalize(s), forced, LineEnding.detect(s)), stamp, digest)
        }
        switch detected {
        case .binary: return (.other(.binary), stamp, digest)
        case .text(let s, let e): return (.text(LineEnding.normalize(s), e, LineEnding.detect(s)), stamp, digest)
        }
    }

    /// Loads the file and returns the text to show (empty when it is not text). The state is settled only after
    /// decoding succeeded. Returns nil when that would replace unsaved edits, or a text that is to be saved, with content
    /// that cannot be read as text, or with none. Nor is a text without edits given up for a file that is gone, when the
    /// user wants it read as another encoding. The text and what is known of the disk stay then.
    package mutating func load(forcing forced: TextEncoding? = nil) -> String? {
        let (result, stamp, digest) = read(forcing: forced)
        let text: String
        switch result {
        case .other(let kind):
            if content == .text, isDirty || isSaveOpen || forced != nil && stamp == nil {
                fileWasLost()
                return nil
            }
            content = kind
            text = ""
            encoding = .utf8
            lineEnding = .lf
        case .text(let s, let e, let le):
            content = .text
            text = s
            encoding = e
            lineEnding = le
        }
        baseStamp = stamp
        baseDigest = digest
        if let stamp { lastMode = stamp.mode }
        askedSave = .none
        isKeptForSwitch = false
        keptMine = false
        changedOnDisk = false
        deletedOnDisk = false
        savedEncoding = encoding
        savedLineEnding = lineEnding
        savedText = text
        textDirty = false
        return text
    }

    // MARK: - Saving

    /// What a save found on disk in the place of the base version. The user is asked about this version, and
    /// the "yes" is for no other. Whoever asks holds on to it: were it kept here, another save of the same
    /// document, made while the question is up, would put what it found in its place.
    package struct FoundVersion: Sendable {
        /// nil when there was no file
        fileprivate let stamp: DiskStamp?
        /// nil for a file that could not be read
        fileprivate let digest: Data?
    }

    package enum SaveError: Error {
        /// Some character cannot be represented in the document's encoding
        case unencodable
        /// The file on disk is not the base version any more, or the path came to mean another file while saving.
        /// Saving again with `overwriting` writes over the version that comes with this.
        case conflict(FoundVersion)
        /// Not open as text
        case notText
        case write(Error)
    }

    package enum SaveResult: Sendable, Equatable {
        case saved
        /// Nothing was unsaved, so nothing was written
        case unchanged
    }

    /// Writes `text` (the editor's current text). This is the only path that writes a document.
    ///
    /// `overwriting` is the user's answer to a conflict: it writes over the version that came with the
    /// conflict, and over no other. What was written while the question was up is a conflict again.
    /// `newEncoding` is another encoding to write in. It becomes the document's when the file is written, and
    /// not when the save comes to nothing.
    /// `target` is the one file the save is meant for (`FileReplacer.target`); nil is the one the path leads to
    /// when it is written. When the path leads elsewhere that is a conflict. So it is when there is no file to
    /// replace, and `creation` does not allow to make one.
    @discardableResult
    package mutating func save(text: String, overwriting found: FoundVersion? = nil, in newEncoding: TextEncoding? = nil,
                               onlyAt target: URL? = nil,
                               creation: FileReplacer.Creation = .anywhere) throws(SaveError) -> SaveResult {
        let encoding = newEncoding ?? encoding
        guard content == .text else { throw .notText }
        // Do not rewrite a file that has nothing unsaved and still exists (keeps mixed line endings as they are)
        if hasNothingToSave(text) {
            diskHoldsText()
            return .unchanged
        }
        saveWasAskedFor(text)
        // A different size is a conflict without reading anything (before encoding and writing start)
        if found == nil, let now = DiskStamp(url), now.size != baseStamp?.size { throw conflict() }
        // The text in memory is LF only. Normalize once more so that a stray CR never becomes CR CR LF
        guard let data = encoding.encode(lineEnding.apply(to: LineEnding.normalize(text))) else { throw .unencodable }
        let outcome: FileReplacer.Outcome
        do {
            // The content is compared right before the replacement, after encoding and writing the temporary file,
            // and against the file that is really replaced (the link target), not against the path
            outcome = try FileReplacer.replace(url, with: data, modeIfMissing: lastMode, onlyAt: target,
                                               creation: creation) { staged in
                DiskStamp(staged.destination) == nil || matchesBase(staged.destination)
                    || found.map { isVersion($0, staged.destination) } == true
            }
        } catch {
            throw .write(error)
        }
        guard outcome == .replaced else { throw conflict() }
        savedText = text
        textDirty = false
        askedSave = .none
        isKeptForSwitch = false
        keptMine = false
        self.encoding = encoding
        savedEncoding = encoding
        savedLineEnding = lineEnding
        changedOnDisk = false
        deletedOnDisk = false
        baseStamp = DiskStamp(target ?? url)
        baseDigest = FileDigest.sha256(data)
        if let baseStamp { lastMode = baseStamp.mode }
        return .saved
    }

    /// Whether saving `text` would write nothing: there is nothing unsaved and the file is there, or this is
    /// no text to save at all
    package mutating func hasNothingToSave(_ text: String) -> Bool {
        guard content == .text else { return true }
        // Settle "is it back at the saved text" now; the editor finds that out with a delay
        if textDirty, isSavedText(text) { textDirty = false }
        // An outside change that was noticed may have been reverted since
        if changedOnDisk, matchesBase(url) { diskReturnedToBase() }
        guard DiskStamp(url) != nil else {
            fileWasLost()
            return false
        }
        // In the place of a file that was gone there can be anything. It can be back as it was, too. (The text still
        // counts as unsaved until a save has seen to that: the file can go again.)
        return !isEdited && (askedSave == .lost || deletedOnDisk ? matchesBase(url) : true)
    }

    /// The save is refused. What the disk holds now is what the user is asked about.
    private func conflict() -> SaveError {
        let stamp = DiskStamp(url)
        return .conflict(FoundVersion(stamp: stamp, digest: stamp == nil ? nil : FileDigest.sha256(contentsOf: url)))
    }

    /// Whether the file holds the version the user was asked about. A file that could not be read then is
    /// told by its stamp alone: it cannot be compared, and a save that kept refusing it would ask for ever.
    private func isVersion(_ found: FoundVersion, _ file: URL) -> Bool {
        guard let stamp = found.stamp, let now = DiskStamp(file) else { return false }
        guard let digest = found.digest else { return now == stamp }
        return now.size == stamp.size && FileDigest.sha256(contentsOf: file) == digest && DiskStamp(file) == now
    }

    /// Whether the file holds the base version. True only when both contents could be read and are equal: two
    /// unreadable sides are not "the same" (that would overwrite an unreadable file without asking). A change
    /// made while comparing also counts as different (the stamps before and after are compared).
    private func matchesBase(_ file: URL) -> Bool {
        guard let expected = baseDigest, let base = baseStamp,
              let before = DiskStamp(file), before.size == base.size,
              let current = FileDigest.sha256(contentsOf: file), current == expected else { return false }
        return DiskStamp(file) == before
    }

    private mutating func diskReturnedToBase() {
        baseStamp = DiskStamp(url)
        changedOnDisk = false
    }

    // MARK: - Changes on disk

    /// Keeps the edits over an outside change. The version on disk now becomes the base, so the next save
    /// overwrites it without asking (and conflicts again if it changes once more). Stays unsaved until written.
    package mutating func keepMine() {
        changedOnDisk = false
        keptMine = true
        baseStamp = DiskStamp(url)
        baseDigest = FileDigest.sha256(contentsOf: url)
        if let baseStamp { lastMode = baseStamp.mode }
    }

    package enum DiskCheck: Equatable {
        /// Nothing to do: the disk holds the base version, or the state only was updated (deleted, banner)
        case unchanged
        /// The file changed and there were no edits: it was loaded again, and this is the text to show
        case reloaded(String)
    }

    /// `checkDisk` would find nothing and change nothing: the file has the date, size, inode and permissions
    /// it was last seen with, and no change is pending. Asked first, because it changes no state.
    package var isAsLastSeen: Bool {
        guard !changedOnDisk, !deletedOnDisk, let baseStamp, lastMode == baseStamp.mode else { return false }
        return DiskStamp(url) == baseStamp
    }

    /// Called when the file watcher reports a change. An unedited document is reloaded; an edited one only gets
    /// the banner (`changedOnDisk`), so the edits are never dropped.
    package mutating func checkDisk() -> DiskCheck {
        guard let stamp = DiskStamp(url) else {
            deletedOnDisk = true
            fileWasLost()
            return .unchanged
        }
        deletedOnDisk = false
        lastMode = stamp.mode
        // The cheap check first: same date, size and inode, and no change pending
        if stamp == baseStamp, !changedOnDisk { return .unchanged }
        // A new date or inode with the same content (touch, an identical rewrite, a reverted change, our own
        // save) is not an outside change
        if matchesBase(url) {
            diskReturnedToBase()
            return .unchanged
        }
        if isDirty {
            changedOnDisk = true
            return .unchanged
        }
        guard let text = load() else {
            changedOnDisk = true
            return .unchanged
        }
        return .reloaded(text)
    }
}
