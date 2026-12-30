import Foundation

/// Which of the user's own images stands for which file or folder: the single choices made in the settings,
/// and one set of icons read in as a whole. The images themselves are files kept by `IconStore`; this names
/// them and says which one a name gets.
///
/// A name is looked up as an icon theme of VS Code does it, so that such a theme reads the same here: the
/// whole name first, then every part after a dot as an extension, the longest first (`a.test.ts` is tried as
/// `test.ts`, then `ts`). At each step the user's single choice comes before the set. Names are compared in
/// lower case.
package struct IconIndex: Sendable, Equatable {
    package enum Kind: String, Sendable, CaseIterable {
        case fileName, fileExtension, folderName
    }

    /// One choice made in the settings
    package struct Rule: Sendable, Equatable, Identifiable {
        package let kind: Kind
        /// In lower case; an extension without its leading dot
        package let name: String
        /// The stored image (`IconStore.url(of:)`)
        package let image: String
        /// For a folder: the image when it is open. nil shows `image` for both.
        package let openImage: String?

        package var id: String { kind.rawValue + ":" + name }

        package init(kind: Kind, name: String, image: String, openImage: String? = nil) {
            self.kind = kind
            self.name = name
            self.image = image
            self.openImage = openImage
        }
    }

    /// From a name to the number of an image of the set
    package struct Tables: Sendable, Equatable {
        package var names: [String: Int] = [:]
        package var extensions: [String: Int] = [:]
        package var folders: [String: Int] = [:]
        package var openFolders: [String: Int] = [:]

        package init() {}

        var isEmpty: Bool { names.isEmpty && extensions.isEmpty && folders.isEmpty && openFolders.isEmpty }
    }

    /// A set of icons read in as a whole
    package struct Pack: Sendable, Equatable {
        package var name: String
        /// The stored images; the tables point into this
        package var images: [String]
        package var base = Tables()
        /// What differs when the window is light
        package var light = Tables()
        /// The images for whatever has no entry of its own. Without them the app's own icons show.
        package var file: Int?
        package var folder: Int?
        package var openFolder: Int?
        /// The opened folder at the head of the tree
        package var rootFolder: Int?

        package init(name: String, images: [String]) {
            self.name = name
            self.images = images
        }

        func image(_ number: Int?) -> String? {
            guard let number, images.indices.contains(number) else { return nil }
            return images[number]
        }
    }

    package private(set) var rules: [Rule] = []
    package var pack: Pack?
    /// From a name to the place of its rule in `rules` (only `openFolders` is not used)
    private var chosen = Tables()

    package init(rules: [Rule] = [], pack: Pack? = nil) {
        self.pack = pack
        for rule in rules { set(rule) }
    }

    package var isEmpty: Bool { rules.isEmpty && pack == nil }

    /// Adds a choice, in place of the one for the same name
    package mutating func set(_ rule: Rule) {
        rules.removeAll { $0.id == rule.id }
        rules.append(rule)
        number()
    }

    package mutating func remove(_ kind: Kind, _ name: String) {
        rules.removeAll { $0.kind == kind && $0.name == name }
        number()
    }

    private mutating func number() {
        chosen = Tables()
        for (place, rule) in rules.enumerated() {
            switch rule.kind {
            case .fileName: chosen.names[rule.name] = place
            case .fileExtension: chosen.extensions[rule.name] = place
            case .folderName: chosen.folders[rule.name] = place
            }
        }
    }

    /// Every stored image that is still named
    package var images: Set<String> {
        var all = Set(pack?.images ?? [])
        for rule in rules {
            all.insert(rule.image)
            if let open = rule.openImage { all.insert(open) }
        }
        return all
    }

    /// The stored image for a file, or nil when the app's own icon shows
    package func file(named name: String, light: Bool) -> String? {
        if isEmpty { return nil }
        let lowered = name.lowercased()
        if let hit = match(lowered, \.names, light) { return hit }
        var rest = Substring(lowered)
        while let dot = rest.firstIndex(of: ".") {
            rest = rest[rest.index(after: dot)...]
            if rest.isEmpty { break }
            if let hit = match(String(rest), \.extensions, light) { return hit }
        }
        return pack?.image(pack?.file)
    }

    /// The stored image for a folder, or nil when the app's own folder shows. The opened folder at the head
    /// of the tree (`root`) is not told by its name.
    package func folder(named name: String, open: Bool, root: Bool = false, light: Bool) -> String? {
        if isEmpty { return nil }
        if root {
            guard let pack else { return nil }
            return pack.image(pack.rootFolder ?? pack.openFolder ?? pack.folder)
        }
        let lowered = name.lowercased()
        if let place = chosen.folders[lowered] {
            let rule = rules[place]
            return open ? rule.openImage ?? rule.image : rule.image
        }
        guard let pack else { return nil }
        if open, let image = pack.image(pack.number(\.openFolders, lowered, light)) { return image }
        if let image = pack.image(pack.number(\.folders, lowered, light)) { return image }
        return pack.image(open ? pack.openFolder ?? pack.folder : pack.folder)
    }

    private func match(_ key: String, _ table: KeyPath<Tables, [String: Int]>, _ light: Bool) -> String? {
        if let place = chosen[keyPath: table][key] { return rules[place].image }
        guard let pack else { return nil }
        return pack.image(pack.number(table, key, light))
    }
}

private extension IconIndex.Pack {
    /// In a light window what the set says for light windows comes first
    func number(_ table: KeyPath<IconIndex.Tables, [String: Int]>, _ key: String, _ inLight: Bool) -> Int? {
        (inLight ? light[keyPath: table][key] : nil) ?? base[keyPath: table][key]
    }
}

// MARK: - As a file

extension IconIndex {
    /// The name of a stored image: the hash of its content and its type. Whatever else an index names is not
    /// used, so that a damaged or foreign index cannot point outside the store.
    package static func isStoredName(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].utf8.count == 64, IconStore.imageTypes.contains(String(parts[1])) else { return false }
        return parts[0].utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102) }
    }

    /// Reads what `json` wrote. Anything that does not fit is left out; nothing fails.
    package init(json: Any?) {
        guard let object = json as? [String: Any] else { return }
        for case let entry as [String: Any] in object["rules"] as? [Any] ?? [] {
            guard let kind = (entry["kind"] as? String).flatMap(Kind.init(rawValue:)),
                  let name = entry["name"] as? String, !name.isEmpty,
                  let image = entry["image"] as? String, Self.isStoredName(image) else { continue }
            let open = (entry["open"] as? String).flatMap { Self.isStoredName($0) ? $0 : nil }
            set(Rule(kind: kind, name: name, image: image, openImage: open))
        }
        if let stored = object["pack"] as? [String: Any], let images = stored["images"] as? [String],
           !images.isEmpty, images.allSatisfy(Self.isStoredName) {
            var pack = Pack(name: stored["name"] as? String ?? "", images: images)
            pack.base = Self.tables(stored["base"])
            pack.light = Self.tables(stored["light"])
            pack.file = stored["file"] as? Int
            pack.folder = stored["folder"] as? Int
            pack.openFolder = stored["openFolder"] as? Int
            pack.rootFolder = stored["rootFolder"] as? Int
            self.pack = pack
        }
    }

    package var json: [String: Any] {
        var object: [String: Any] = ["version": 1]
        object["rules"] = rules.map { rule -> [String: Any] in
            var entry: [String: Any] = ["kind": rule.kind.rawValue, "name": rule.name, "image": rule.image]
            if let open = rule.openImage { entry["open"] = open }
            return entry
        }
        if let pack {
            var stored: [String: Any] = ["name": pack.name, "images": pack.images, "base": Self.json(pack.base)]
            if !pack.light.isEmpty { stored["light"] = Self.json(pack.light) }
            stored["file"] = pack.file
            stored["folder"] = pack.folder
            stored["openFolder"] = pack.openFolder
            stored["rootFolder"] = pack.rootFolder
            object["pack"] = stored
        }
        return object
    }

    private static func tables(_ json: Any?) -> Tables {
        var tables = Tables()
        guard let object = json as? [String: Any] else { return tables }
        tables.names = object["names"] as? [String: Int] ?? [:]
        tables.extensions = object["extensions"] as? [String: Int] ?? [:]
        tables.folders = object["folders"] as? [String: Int] ?? [:]
        tables.openFolders = object["openFolders"] as? [String: Int] ?? [:]
        return tables
    }

    private static func json(_ tables: Tables) -> [String: Any] {
        ["names": tables.names, "extensions": tables.extensions, "folders": tables.folders,
         "openFolders": tables.openFolders]
    }
}
