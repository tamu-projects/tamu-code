import Foundation

/// Where a document is, and what may be read on its behalf. Only `FileAccess` creates these, so every document
/// and viewer gets its location through the same place.
package struct DocumentLocation: Sendable, Hashable {
    /// The file itself (canonical path)
    package let file: URL
    /// The folder the user selected, when the file lies in it. nil for a file that was opened on its own.
    package let readableFolder: URL?

    /// The path relative to the readable folder (nil for a file opened on its own)
    package var relativePath: String? { readableFolder.flatMap { FilePath.relative(file, to: $0) } }

    /// The folder that related files (the stylesheet and images next to an HTML or Markdown file) may be read
    /// from, on behalf of the document: the selected folder, or, for a file opened on its own, the folder the
    /// file is in. (Without that, a page opened from Finder showed without its stylesheet and images.)
    /// The web previews ask here for every file they read. The 3D viewer does not: SceneKit reads the
    /// textures a model names by itself.
    /// nil when that folder is one that holds far more than the document's own files: the file itself is all
    /// that may be read then, and a viewer shows the document with the other parts missing.
    ///
    /// Under App Sandbox a file opened on its own grants access to nothing else, so this will depend on a
    /// permission there.
    package var relatedFilesFolder: URL? {
        if let readableFolder { return readableFolder }
        let parent = file.deletingLastPathComponent()
        return Self.holdsTooMuch(parent) ? nil : parent
    }

    /// Whether a related file may be read. Decided on the real path, so a link that points out of the folder is refused.
    package func mayRead(_ related: URL) -> Bool {
        let target = FilePath.canonical(related)
        if target.path == file.path { return true }
        guard let folder = relatedFilesFolder else { return false }
        return FilePath.relative(target, to: folder) != nil
    }

    /// The root of the disk and the home folder are not opened up for a file that merely lies in them
    package static func holdsTooMuch(_ folder: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let path = FilePath.canonical(folder).path
        return path == "/" || path == FilePath.canonical(home).path
    }
}

/// The single route by which files and folders enter the app. It keeps "the folder the user selected" apart from
/// "files opened on their own", which is the distinction App Sandbox makes. There is no sandbox yet; when it is
/// added, the security-scoped bookmarks are stored and restored here and the callers stay as they are.
package struct FileAccess: Sendable, Equatable {
    /// The selected folder (canonical path). Everything below it may be read.
    package private(set) var folder: URL?
    /// Files outside the folder that were opened on their own (canonical paths), in the order they were opened
    package private(set) var standaloneFiles: [URL] = []

    package init() {}

    /// Selects the folder to work in and returns its canonical path. Files opened on their own are forgotten:
    /// the caller closes its documents before it switches folders.
    @discardableResult
    package mutating func selectFolder(_ url: URL) -> URL {
        let folder = FilePath.canonical(url)
        self.folder = folder
        standaloneFiles = []
        return folder
    }

    /// Opens a file. A file below the selected folder belongs to it; any other file is remembered as opened on its own.
    package mutating func open(_ url: URL) -> DocumentLocation { open(location(of: url)) }

    /// Opens a file by the location that was just asked for (`location(of:)`), without resolving its path again
    package mutating func open(_ location: DocumentLocation) -> DocumentLocation {
        if location.readableFolder == nil, !standaloneFiles.contains(location.file) {
            standaloneFiles.append(location.file)
        }
        return location
    }

    /// Forgets a file that was opened on its own (its document was closed)
    package mutating func close(_ location: DocumentLocation) {
        standaloneFiles.removeAll { $0 == location.file }
    }

    /// The location a file would get, without remembering it
    package func location(of url: URL) -> DocumentLocation {
        let file = FilePath.canonical(url)
        let inFolder = folder.map { FilePath.relative(file, to: $0) != nil } ?? false
        return DocumentLocation(file: file, readableFolder: inFolder ? folder : nil)
    }
}
