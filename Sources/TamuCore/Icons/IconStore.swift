import Foundation

/// The user's own icons on disk: copies of the images they chose, and the index that says what each stands
/// for. The copies are what the app shows, so the files the user chose can be moved or deleted afterwards.
///
/// This is one of the three places outside the opened folder where the app writes files (the others are the
/// settings file, next to it, and `IconCache`, which holds nothing that is the user's), and it writes nowhere
/// but into its own directory:
/// - An image is stored under the hash of its content. Nothing from the user's file names or from a theme's
///   paths becomes part of a path here, and the same image is kept once.
/// - The index is written after the images it names, and atomically: stopped half way, the previous index
///   still stands.
/// - Only the images that the index named until a change and names no more are deleted, after the index
///   was written. Nothing else in the store's folder is touched, and no folder is ever deleted.
/// - An index that is there and cannot be read shows nothing, and nothing is changed while it is there: it
///   is not written over, and the images it may name stay. They are the only copies. The same goes for an
///   index that holds anything the app does not understand, except that what can be read of it shows.
/// - An image that is in the store already is used again only when its content is the image's.
///
/// Every call blocks on the disk: call from outside the main thread.
package struct IconStore: Sendable {
    package enum Failure: Error, Equatable, Sendable {
        /// Not a name a rule can be for: empty, or with a slash in it
        case invalidName
        /// Not a regular file of a type that is kept
        case notAnImage(String)
        case tooLarge(String)
        /// The folder names no image that could be taken
        case noIcons
        /// There is an index, and it cannot be read: nothing is changed until it can
        case unreadableIndex
        case failed(String)
    }

    /// The index after a change, and why the change was not made
    package struct Outcome: Sendable {
        package var index: IconIndex
        package var failure: Failure?
        /// Images a set named that were not taken
        package var skipped = 0

        package init(index: IconIndex, failure: Failure? = nil, skipped: Int = 0) {
            self.index = index
            self.failure = failure
            self.skipped = skipped
        }
    }

    package static let imageTypes: Set<String> = ["svg", "png"]
    /// The largest image that is kept, in bytes
    package static let imageLimit = 1 << 20

    package let directory: URL

    package init(directory: URL) { self.directory = directory }

    /// In the user's Application Support, under the app's own name
    package static var standard: IconStore? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return IconStore(directory: support.appendingPathComponent(AppDefaults.domain).appendingPathComponent("Icons"))
    }

    private var indexFile: URL { directory.appendingPathComponent("index.json") }
    private var imageDirectory: URL { directory.appendingPathComponent("images", isDirectory: true) }

    package func url(of image: String) -> URL { imageDirectory.appendingPathComponent(image) }

    /// What there is to show. An index that cannot be read shows nothing; one that holds something the app
    /// does not understand shows the rest.
    package func load() -> IconIndex {
        (try? read().index) ?? IconIndex()
    }

    /// The index as the file has it. No index yet is an empty one; one that is there and cannot be read (not
    /// this version's, or damaged) is an error, so that it is not written over and its images are not swept
    /// away. `complete` is false when the file says something the index does not hold (an entry that is no
    /// rule, a key the app never wrote): writing the index back would drop that.
    private func read() throws -> (index: IconIndex, complete: Bool) {
        guard FileManager.default.fileExists(atPath: indexFile.path) else { return (IconIndex(), true) }
        guard let data = try? Data(contentsOf: indexFile),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              object["version"] as? Int == 1 else { throw Failure.unreadableIndex }
        let index = IconIndex(json: object)
        return (index, NSDictionary(dictionary: index.json).isEqual(to: object))
    }

    /// Makes a change to the index and writes it. `change` returns how many images were not taken; it puts
    /// images into the store with the function it is handed. A change that fails takes back the images it
    /// stored.
    private func change(_ change: (inout IconIndex, _ keep: (URL) throws -> String) throws -> Int) -> Outcome {
        var stored: [String] = []
        do {
            let (old, complete) = try read()
            // Written back, what was not understood would be gone, and so would the images it names: one
            // entry that does not fit among the rules made every choice and every image go
            guard complete else { throw Failure.unreadableIndex }
            var index = old
            let skipped = try change(&index) { try keep($0, noting: &stored) }
            try write(index, replacing: old)
            return Outcome(index: index, skipped: skipped)
        } catch {
            for image in stored { unlink(url(of: image).path) }
            return Outcome(index: load(), failure: (error as? Failure) ?? .failed(error.localizedDescription))
        }
    }

    /// The name as a rule keeps it: in lower case, and an extension without the dots before it
    package static func ruleName(_ text: String, _ kind: IconIndex.Kind) -> String? {
        var name = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if kind == .fileExtension { name = String(name.drop { $0 == "." }) }
        guard !name.isEmpty, !name.contains(where: { $0 == "/" || $0 == "\0" || $0.isNewline }) else { return nil }
        return name
    }

    /// Sets the image for a name, in place of an earlier choice for the same name
    package func add(_ kind: IconIndex.Kind, _ text: String, image: URL, openImage: URL? = nil) -> Outcome {
        change { index, keep in
            guard let name = Self.ruleName(text, kind) else { throw Failure.invalidName }
            let stored = try keep(image)
            let open = kind == .folderName ? try openImage.map(keep) : nil
            index.set(IconIndex.Rule(kind: kind, name: name, image: stored, openImage: open))
            return 0
        }
    }

    package func remove(_ kind: IconIndex.Kind, _ name: String) -> Outcome {
        change { index, _ in
            index.remove(kind, name)
            return 0
        }
    }

    /// Reads a set of icons from a folder (`IconPackReader`), in place of the set that was there
    package func importPack(from folder: URL) -> Outcome {
        change { index, keep in
            let source = try IconPackReader.read(folder)
            var pack = source.pack
            pack.images = try source.files.map(keep)
            index.pack = pack
            return source.skipped
        }
    }

    package func removePack() -> Outcome {
        change { index, _ in
            index.pack = nil
            return 0
        }
    }

    /// What was read is the image its name says. A damaged one can still be drawn, and is written again when it is chosen
    /// again: also while it is being drawn, so the file is not asked a second time.
    package static func isIntact(_ image: Data, as stored: String) -> Bool {
        stored.hasPrefix(FileDigest.hex(FileDigest.sha256(image)))
    }

    /// Copies an image into the store and returns the name it is kept under. A name that was not in the
    /// store before is added to `created`.
    private func keep(_ image: URL, noting created: inout [String]) throws -> String {
        let name = image.lastPathComponent
        let type = image.pathExtension.lowercased()
        // A link the user chose is followed: what is kept is the image it leads to
        let values = try? FilePath.canonical(image).resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard Self.imageTypes.contains(type), values?.isRegularFile == true, let size = values?.fileSize else {
            throw Failure.notAnImage(name)
        }
        guard size <= Self.imageLimit else { throw Failure.tooLarge(name) }
        let data = try Data(contentsOf: image)
        // The file can have grown since it was measured
        guard data.count <= Self.imageLimit else { throw Failure.tooLarge(name) }
        let stored = FileDigest.hex(FileDigest.sha256(data)) + "." + type
        let destination = url(of: stored)
        // A file of that name with other content (damaged, cut short) is not the image: it is written again
        let existing = try? Data(contentsOf: destination)
        if existing != data {
            try FileManager.default.createDirectory(at: imageDirectory, withIntermediateDirectories: true)
            try data.write(to: destination, options: .atomic)
            if existing == nil { created.append(stored) }
        }
        return stored
    }

    /// Writes the index, then deletes the stored images that `old` named and it no longer names: the files
    /// of this change. Nothing else in the folder is looked at; an image that is named like a stored one and
    /// that the index never named stays (another instance of the app may have stored it a moment ago).
    /// `unlink` takes a file away, and never a folder with what is in it.
    private func write(_ index: IconIndex, replacing old: IconIndex) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: index.json)
        try data.write(to: indexFile, options: .atomic)
        for image in old.images.subtracting(index.images) { unlink(url(of: image).path) }
    }
}
