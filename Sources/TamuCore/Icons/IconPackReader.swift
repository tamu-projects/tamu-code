import Foundation

/// Reads a folder with a set of icons the user chose, and says which image stands for which name. Nothing is
/// copied here (`IconStore.importPack` does that).
///
/// Two kinds of folder are understood:
/// - An icon theme of VS Code: a folder whose `package.json` names the theme's file (`contributes.iconThemes`),
///   or that has the theme's file (a JSON with `iconDefinitions`) directly in it. Read from it are
///   `fileNames`, `fileExtensions`, `folderNames`, `folderNamesExpanded`, the same four under `light`, and
///   the images for everything else (`file`, `folder`, `folderExpanded`, `rootFolderExpanded`). Names that
///   are told by the folder they are in (`.github/workflows`) and languages are left out.
/// - A folder of images named after what they stand for: `py.svg` for the extension `py` and for a file
///   called `py`, `folder-src.svg` and `folder-src-open.svg` for a folder `src`, `file`, `folder` and
///   `folder-open` for everything else, and `_light` at the end of a name for the light window.
///
/// An image is taken only when it is a regular file inside the chosen folder, of a type the store keeps and
/// not above its limit; whatever else the folder names is counted in `skipped`.
package enum IconPackReader {
    package struct Source: Sendable {
        /// The set without its stored images yet: its tables point into `files`
        package var pack: IconIndex.Pack
        /// The images to copy
        package var files: [URL] = []
        /// Images that were named but not taken
        package var skipped = 0
    }

    /// No set has more images than this, or more bytes in all
    package static let imageCountLimit = 5_000
    package static let byteLimit = 64 << 20
    static let manifestLimit = 16 << 20

    package static func read(_ folder: URL) throws -> Source {
        let root = FilePath.canonical(folder)
        var images = Images(root: root.path)
        var source = Source(pack: IconIndex.Pack(name: root.lastPathComponent, images: []))
        if let theme = theme(in: root) {
            if let label = theme.label { source.pack.name = label }
            read(theme.manifest, at: theme.directory, into: &source.pack, &images)
        } else {
            readNamedImages(in: root, into: &source.pack, &images)
        }
        source.files = images.files
        source.skipped = images.skipped
        guard !source.files.isEmpty else { throw IconStore.Failure.noIcons }
        return source
    }

    // MARK: - An icon theme of VS Code

    private static func theme(in root: URL) -> (manifest: [String: Any], directory: URL, label: String?)? {
        if let package = object(at: root.appendingPathComponent("package.json")),
           let themes = (package["contributes"] as? [String: Any])?["iconThemes"] as? [[String: Any]] {
            for theme in themes {
                guard let path = theme["path"] as? String else { continue }
                let url = URL(fileURLWithPath: path, relativeTo: root).standardizedFileURL
                if let manifest = object(at: url), manifest["iconDefinitions"] != nil {
                    return (manifest, url.deletingLastPathComponent(), theme["label"] as? String)
                }
            }
        }
        for name in entries(of: root) where name.lowercased().hasSuffix(".json") {
            if let manifest = object(at: root.appendingPathComponent(name)), manifest["iconDefinitions"] != nil {
                return (manifest, root, nil)
            }
        }
        return nil
    }

    /// The names in the folder, in an order that does not change from one reading to the next
    private static func entries(of root: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).sorted()
    }

    private static func object(at url: URL) -> [String: Any]? {
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= manifestLimit,
              let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func read(_ manifest: [String: Any], at directory: URL, into pack: inout IconIndex.Pack, _ images: inout Images) {
        let definitions = manifest["iconDefinitions"] as? [String: Any] ?? [:]
        // A theme names a few hundred images many thousand times: each is looked for on the disk once
        var numbers: [String: Int] = [:]
        func number(_ definition: Any?) -> Int? {
            guard let name = definition as? String else { return nil }
            if let known = numbers[name] { return known < 0 ? nil : known }
            let path = (definitions[name] as? [String: Any])?["iconPath"] as? String
            let number = path.flatMap { images.number(of: URL(fileURLWithPath: $0, relativeTo: directory).absoluteURL) }
            numbers[name] = number ?? -1
            return number
        }
        func table(_ section: [String: Any], _ key: String) -> [String: Int] {
            var table: [String: Int] = [:]
            for (name, definition) in section[key] as? [String: Any] ?? [:] where !name.contains("/") {
                if let number = number(definition) { table[name.lowercased()] = number }
            }
            return table
        }
        func tables(_ section: [String: Any]) -> IconIndex.Tables {
            var tables = IconIndex.Tables()
            tables.names = table(section, "fileNames")
            tables.extensions = table(section, "fileExtensions")
            tables.folders = table(section, "folderNames")
            tables.openFolders = table(section, "folderNamesExpanded")
            return tables
        }
        pack.base = tables(manifest)
        pack.light = tables(manifest["light"] as? [String: Any] ?? [:])
        pack.file = number(manifest["file"])
        pack.folder = number(manifest["folder"])
        pack.openFolder = number(manifest["folderExpanded"])
        pack.rootFolder = number(manifest["rootFolderExpanded"])
    }

    // MARK: - A folder of images named after what they stand for

    private static func readNamedImages(in root: URL, into pack: inout IconIndex.Pack, _ images: inout Images) {
        for entry in entries(of: root) {
            let url = root.appendingPathComponent(entry)
            guard IconStore.imageTypes.contains(url.pathExtension.lowercased()) else { continue }
            var name = url.deletingPathExtension().lastPathComponent.lowercased()
            let light = name.hasSuffix("_light")
            if light { name.removeLast("_light".count) }
            guard !name.isEmpty, let number = images.number(of: url) else { continue }
            if !light, name == "file" { pack.file = number; continue }
            if !light, name == "folder" { pack.folder = number; continue }
            if !light, name == "folder-open" { pack.openFolder = number; continue }
            var tables = light ? pack.light : pack.base
            if name.hasPrefix("folder-") {
                let folder = name.dropFirst("folder-".count)
                if folder.hasSuffix("-open"), folder.count > "-open".count {
                    tables.openFolders[String(folder.dropLast("-open".count))] = number
                } else {
                    tables.folders[String(folder)] = number
                }
            } else {
                tables.names[name] = number
                tables.extensions[name] = number
            }
            if light { pack.light = tables } else { pack.base = tables }
        }
    }

    /// The images taken so far. A file is numbered once however many names point to it.
    private struct Images {
        /// The real path of the chosen folder
        let root: String
        var files: [URL] = []
        var skipped = 0
        private var bytes = 0
        /// By real path; below zero for a file that was looked at and not taken
        private var known: [String: Int] = [:]

        init(root: String) { self.root = root }

        mutating func number(of url: URL) -> Int? {
            let real = FilePath.canonical(url)
            if let seen = known[real.path] { return seen < 0 ? nil : seen }
            let number = take(real)
            known[real.path] = number ?? -1
            if number == nil { skipped += 1 }
            return number
        }

        private mutating func take(_ real: URL) -> Int? {
            guard FilePath.isBelow(real.path, root), IconStore.imageTypes.contains(real.pathExtension.lowercased()),
                  let values = try? real.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true, let size = values.fileSize, size <= IconStore.imageLimit,
                  files.count < imageCountLimit, bytes + size <= byteLimit else { return nil }
            bytes += size
            files.append(real)
            return files.count - 1
        }
    }
}
