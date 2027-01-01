import AppKit
import Testing
import TamuCore
@testable import TamuCode

/// A small image, different for every color
private func svg(_ color: String) -> String {
    "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 16 16\"><rect width=\"16\" height=\"16\" fill=\"\(color)\"/></svg>"
}

@Suite struct IconIndexTests {
    private func pack() -> IconIndex.Pack {
        var pack = IconIndex.Pack(name: "set", images: (0..<12).map { "image\($0)" })
        pack.base.names = ["dockerfile": 0, "vite.config.ts": 1]
        pack.base.extensions = ["ts": 2, "test.ts": 3, "d.ts": 4, "gitignore": 5]
        pack.base.folders = ["src": 6]
        pack.base.openFolders = ["src": 7]
        pack.light.extensions = ["ts": 8]
        return pack
    }

    @Test func aNameIsTriedWholeThenByItsExtensionsTheLongestFirst() {
        let index = IconIndex(pack: pack())
        #expect(index.file(named: "Dockerfile", light: false) == "image0")
        #expect(index.file(named: "main.ts", light: false) == "image2")
        #expect(index.file(named: "parser.test.ts", light: false) == "image3")
        #expect(index.file(named: "types.d.ts", light: false) == "image4")
        #expect(index.file(named: "a.b.TS", light: false) == "image2")
        // The whole name comes before any extension
        #expect(index.file(named: "vite.config.ts", light: false) == "image1")
        // What follows a leading dot counts as an extension too, as in VS Code
        #expect(index.file(named: ".gitignore", light: false) == "image5")
        // Nothing for the name, and the set has no image for everything else: the app's own icon
        #expect(index.file(named: "notes.txt", light: false) == nil)
        #expect(index.file(named: "ts", light: false) == nil)
        #expect(index.file(named: "trailing.", light: false) == nil)
        #expect(IconIndex().file(named: "main.ts", light: false) == nil)
    }

    @Test func theUsersOwnChoiceComesBeforeTheSetAtEachStep() {
        var index = IconIndex(pack: pack())
        index.set(IconIndex.Rule(kind: .fileExtension, name: "ts", image: "mine"))
        #expect(index.file(named: "main.ts", light: false) == "mine")
        #expect(index.file(named: "main.ts", light: true) == "mine")
        // The set's longer extension and whole name say more than the user's shorter one
        #expect(index.file(named: "parser.test.ts", light: false) == "image3")
        #expect(index.file(named: "vite.config.ts", light: false) == "image1")
        index.set(IconIndex.Rule(kind: .fileName, name: "vite.config.ts", image: "mine2"))
        #expect(index.file(named: "Vite.Config.ts", light: false) == "mine2")
        // A second choice for the same name replaces the first
        index.set(IconIndex.Rule(kind: .fileExtension, name: "ts", image: "mine3"))
        #expect(index.rules.count == 2)
        #expect(index.file(named: "main.ts", light: false) == "mine3")
        index.remove(.fileExtension, "ts")
        #expect(index.file(named: "main.ts", light: false) == "image2")
        #expect(index.images == Set(pack().images + ["mine2"]))
    }

    @Test func aLightWindowTakesWhatTheSetSaysForLightFirst() {
        let index = IconIndex(pack: pack())
        #expect(index.file(named: "main.ts", light: true) == "image8")
        #expect(index.file(named: "parser.test.ts", light: true) == "image3")
    }

    @Test func aFolderShowsItsOpenImageWhenItHasOne() {
        var index = IconIndex(pack: pack())
        #expect(index.folder(named: "SRC", open: false, light: false) == "image6")
        #expect(index.folder(named: "src", open: true, light: false) == "image7")
        #expect(index.folder(named: "other", open: true, light: false) == nil)
        // The opened folder at the head of the tree is not told by its name
        #expect(index.folder(named: "src", open: true, root: true, light: false) == nil)

        index.set(IconIndex.Rule(kind: .folderName, name: "docs", image: "closed"))
        #expect(index.folder(named: "docs", open: true, light: false) == "closed")
        index.set(IconIndex.Rule(kind: .folderName, name: "src", image: "closed", openImage: "open"))
        #expect(index.folder(named: "src", open: false, light: false) == "closed")
        #expect(index.folder(named: "src", open: true, light: false) == "open")
    }

    @Test func aSetCanBringImagesForEverythingElse() {
        var pack = pack()
        pack.file = 9
        pack.folder = 10
        var index = IconIndex(pack: pack)
        #expect(index.file(named: "notes.txt", light: false) == "image9")
        #expect(index.folder(named: "other", open: false, light: false) == "image10")
        // Without an open one the closed one serves, also at the head of the tree
        #expect(index.folder(named: "other", open: true, light: false) == "image10")
        #expect(index.folder(named: "x", open: true, root: true, light: false) == "image10")
        pack.openFolder = 11
        pack.rootFolder = 0
        index = IconIndex(pack: pack)
        #expect(index.folder(named: "other", open: true, light: false) == "image11")
        #expect(index.folder(named: "x", open: true, root: true, light: false) == "image0")
        // A number that points nowhere is no image
        pack.file = 99
        #expect(IconIndex(pack: pack).file(named: "notes.txt", light: false) == nil)
    }

    @Test func onlyNamesTheStoreGaveAreReadBack() {
        let good = String(repeating: "ab", count: 32) + ".svg"
        #expect(IconIndex.isStoredName(good))
        #expect(!IconIndex.isStoredName("../" + good))
        #expect(!IconIndex.isStoredName(String(repeating: "AB", count: 32) + ".svg"))
        #expect(!IconIndex.isStoredName(String(repeating: "ab", count: 32) + ".html"))
        #expect(!IconIndex.isStoredName(String(repeating: "ab", count: 32)))
        let index = IconIndex(json: [
            "rules": [["kind": "fileExtension", "name": "py", "image": good],
                      ["kind": "fileExtension", "name": "rb", "image": "../../etc/passwd"],
                      ["kind": "nothing", "name": "x", "image": good],
                      ["kind": "folderName", "name": "src", "image": good, "open": "/tmp/x.svg"]],
            "pack": ["name": "set", "images": [good, "../outside.svg"], "base": ["extensions": ["ts": 0]]],
        ])
        #expect(index.rules.map(\.name) == ["py", "src"])
        #expect(index.rules.last?.openImage == nil)
        // A set with an image that is not the store's is not used at all
        #expect(index.pack == nil)
        #expect(IconIndex(json: "nonsense").isEmpty)
        #expect(IconIndex(json: nil).isEmpty)
    }
}

@Suite struct IconStoreTests {
    private struct Harness {
        let vault = try! TempDir()
        let source = try! TempDir()
        var store: IconStore { IconStore(directory: vault.path("Icons")) }
        func stored() throws -> [String] { (try? vault.entries("Icons/images")) ?? [] }
    }

    @Test func theImageIsCopiedSoTheChosenFileCanGoAway() throws {
        let h = Harness()
        let image = try h.source.file("python.svg", svg("blue"))
        let outcome = h.store.add(.fileExtension, " .PY ", image: image)
        #expect(outcome.failure == nil)
        let rule = try #require(outcome.index.rules.first)
        #expect(rule.kind == .fileExtension)
        #expect(rule.name == "py")
        #expect(IconIndex.isStoredName(rule.image))
        try FileManager.default.removeItem(at: image)
        // What was written is what another launch reads
        let again = h.store.load()
        #expect(again == outcome.index)
        #expect(again.file(named: "main.py", light: false) == rule.image)
        #expect(try Data(contentsOf: h.store.url(of: rule.image)) == Data(svg("blue").utf8))
        #expect(try h.vault.entries("Icons") == ["images", "index.json"])
    }

    @Test func anImageNoLongerNamedIsDeletedAndOneStillNamedStays() throws {
        let h = Harness()
        let blue = try h.source.file("blue.svg", svg("blue"))
        let red = try h.source.file("red.svg", svg("red"))
        _ = h.store.add(.fileExtension, "py", image: blue)
        _ = h.store.add(.fileExtension, "rb", image: blue)
        // The same image is kept once
        #expect(try h.stored().count == 1)
        _ = h.store.add(.fileExtension, "py", image: red)
        #expect(try h.stored().count == 2)
        _ = h.store.remove(.fileExtension, "rb")
        #expect(try h.stored().count == 1)
        let last = h.store.remove(.fileExtension, "py")
        #expect(last.index.isEmpty)
        #expect(try h.stored().isEmpty)
        // Whatever else is in the store's folder is not the store's to delete
        try h.vault.file("Icons/images/notes.txt", "mine")
        _ = h.store.add(.fileExtension, "py", image: red)
        _ = h.store.remove(.fileExtension, "py")
        #expect(try h.stored() == ["notes.txt"])
    }

    @Test func aFolderCanHaveAnImageForWhenItIsOpen() throws {
        let h = Harness()
        let closed = try h.source.file("closed.png", Data([1, 2, 3]))
        let open = try h.source.file("open.svg", svg("green"))
        let outcome = h.store.add(.folderName, "Src", image: closed, openImage: open)
        let rule = try #require(outcome.index.rules.first)
        #expect(rule.name == "src")
        #expect(rule.image.hasSuffix(".png"))
        #expect(outcome.index.folder(named: "src", open: true, light: false) == rule.openImage)
        #expect(try h.stored().count == 2)
        // Only a folder has one
        let file = h.store.add(.fileName, "Makefile", image: closed, openImage: open)
        #expect(file.index.rules.last?.openImage == nil)
    }

    @Test func whatIsNotAnImageOrHasNoUsableNameIsRefusedAndChangesNothing() throws {
        let h = Harness()
        let image = try h.source.file("ok.svg", svg("blue"))
        _ = h.store.add(.fileExtension, "py", image: image)
        let before = h.store.load()

        #expect(h.store.add(.fileExtension, "rb", image: try h.source.file("notes.txt", "x")).failure == .notAnImage("notes.txt"))
        #expect(h.store.add(.fileExtension, "rb", image: try h.source.folder("dir.svg")).failure == .notAnImage("dir.svg"))
        #expect(h.store.add(.fileExtension, "rb", image: h.source.path("missing.svg")).failure == .notAnImage("missing.svg"))
        let big = try h.source.file("big.png", Data(count: IconStore.imageLimit + 1))
        #expect(h.store.add(.fileExtension, "rb", image: big).failure == .tooLarge("big.png"))
        #expect(h.store.add(.fileExtension, " . ", image: image).failure == .invalidName)
        #expect(h.store.add(.fileName, "a/b", image: image).failure == .invalidName)
        #expect(h.store.add(.folderName, "", image: image).failure == .invalidName)
        // The image for the open folder is checked too, and nothing is half done
        #expect(h.store.add(.folderName, "src", image: image, openImage: big).failure == .tooLarge("big.png"))

        #expect(h.store.load() == before)
        #expect(try h.stored().count == 1)
    }

    @Test func anIndexThatCannotBeReadCountsAsEmptyAndDeletesNothing() throws {
        let h = Harness()
        let image = try h.source.file("ok.svg", svg("blue"))
        _ = h.store.add(.fileExtension, "py", image: image)
        try h.vault.file("Icons/index.json", "{ not json")
        #expect(h.store.load().isEmpty)
        #expect(try h.stored().count == 1)
        // No store at all is empty too
        #expect(IconStore(directory: h.vault.path("nowhere")).load().isEmpty)
    }

    /// The stored images are the only copies (the user was told the files they chose can go). An index that
    /// is there but cannot be read, or that another version wrote, is not written over, and the images it
    /// may name are not swept away as unnamed.
    @Test(arguments: ["{ not json", #"{"version": 2, "rules": []}"#, "[]"])
    func nothingIsChangedWhileTheIndexCannotBeRead(damaged: String) throws {
        let h = Harness()
        let blue = try h.source.file("blue.svg", svg("blue"))
        let red = try h.source.file("red.svg", svg("red"))
        try h.source.file("set/rb.svg", svg("crimson"))
        _ = h.store.add(.fileExtension, "py", image: blue)
        let kept = try h.stored()
        try h.vault.file("Icons/index.json", damaged)

        #expect(h.store.add(.fileExtension, "rb", image: red).failure == .unreadableIndex)
        #expect(h.store.remove(.fileExtension, "py").failure == .unreadableIndex)
        #expect(h.store.importPack(from: h.source.path("set")).failure == .unreadableIndex)
        #expect(h.store.removePack().failure == .unreadableIndex)
        #expect(try h.stored() == kept)
        #expect(try h.vault.read("Icons/index.json") == damaged)
    }

    /// An index that reads as JSON and holds something the app does not understand (an entry that is no
    /// rule, a rule without its image, a key it never wrote). Written back, that part would be gone, and the
    /// images the rest of it names would be swept away with it: one `null` among the rules made every
    /// choice and every image go. What can be read still shows.
    @Test(arguments: [#"{"rules": [null]}"#, #"{"rules": [{"kind": "fileExtension", "name": "rb"}]}"#,
                      #"{"rules": [{"kind": "somethingNew", "name": "x", "image": "IMAGE"}]}"#,
                      #"{"rules": [{"kind": "folderName", "name": "src", "image": "IMAGE", "open": "../x.svg"}]}"#,
                      #"{"pack": {"name": "set", "images": ["IMAGE", "../outside.svg"], "base": {}}}"#,
                      #"{"somethingElse": {"kept": true}}"#])
    func nothingIsChangedWhileTheIndexHoldsWhatIsNotUnderstood(damage: String) throws {
        let h = Harness()
        let blue = try h.source.file("blue.svg", svg("blue"))
        let red = try h.source.file("red.svg", svg("red"))
        try h.source.file("set/rb.svg", svg("crimson"))
        let rule = try #require(h.store.add(.fileExtension, "py", image: blue).index.rules.first)
        let kept = try h.stored()

        // What the damage says is added to what the store wrote
        let file = h.vault.path("Icons/index.json")
        var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let added = try #require(JSONSerialization.jsonObject(
            with: Data(damage.replacingOccurrences(of: "IMAGE", with: rule.image).utf8)) as? [String: Any])
        for (key, value) in added {
            object[key] = key == "rules" ? (object["rules"] as? [Any] ?? []) + (value as? [Any] ?? []) : value
        }
        try JSONSerialization.data(withJSONObject: object).write(to: file)
        let damaged = try Data(contentsOf: file)

        #expect(h.store.add(.fileExtension, "rb", image: red).failure == .unreadableIndex)
        #expect(h.store.remove(.fileExtension, "py").failure == .unreadableIndex)
        #expect(h.store.importPack(from: h.source.path("set")).failure == .unreadableIndex)
        #expect(h.store.removePack().failure == .unreadableIndex)
        #expect(try h.stored() == kept)
        #expect(try Data(contentsOf: file) == damaged)
        #expect(h.store.load().file(named: "main.py", light: false) == rule.image)
    }

    /// The store deletes the images its index named until the change and names no more: its own files, and
    /// nothing else that is in the folder. Not a file named like a stored image that the index never named
    /// (another instance of the app may have stored it a moment ago), and never a folder.
    @Test func onlyWhatTheIndexNamedIsSweptAndNeverAFolder() throws {
        let h = Harness()
        let blue = try h.source.file("blue.svg", svg("blue"))
        let red = try h.source.file("red.svg", svg("red"))
        let rule = try #require(h.store.add(.fileExtension, "py", image: blue).index.rules.first)
        let stranger = String(repeating: "0a", count: 32) + ".svg"
        try h.vault.file("Icons/images/" + stranger, svg("green"))
        _ = h.store.add(.fileExtension, "py", image: red)
        #expect(try !h.stored().contains(rule.image))
        #expect(try h.stored().contains(stranger))

        // A folder stands where the image named by the index was
        let named = try #require(h.store.load().rules.first).image
        try FileManager.default.removeItem(at: h.store.url(of: named))
        try h.vault.file("Icons/images/" + named + "/inner.txt", "kept")
        #expect(h.store.remove(.fileExtension, "py").failure == nil)
        #expect(try h.vault.read("Icons/images/" + named + "/inner.txt") == "kept")
    }

    /// An image is kept under the hash of its content. A file of that name with other content (damaged, cut
    /// short) is not the image: choosing the image again puts it right.
    @Test func aStoredImageThatIsNotWhatItsNameSaysIsWrittenAgain() throws {
        let h = Harness()
        let blue = try h.source.file("blue.svg", svg("blue"))
        let rule = try #require(h.store.add(.fileExtension, "py", image: blue).index.rules.first)
        try Data("cut sho".utf8).write(to: h.store.url(of: rule.image))

        #expect(h.store.add(.fileExtension, "rb", image: blue).failure == nil)
        #expect(try Data(contentsOf: h.store.url(of: rule.image)) == Data(svg("blue").utf8))
    }

    /// A change that fails leaves none of the images it had already stored
    @Test func aChangeThatFailsTakesBackTheImagesItStored() throws {
        let h = Harness()
        let closed = try h.source.file("closed.svg", svg("blue"))
        let big = try h.source.file("big.png", Data(count: IconStore.imageLimit + 1))
        #expect(h.store.add(.folderName, "src", image: closed, openImage: big).failure == .tooLarge("big.png"))
        #expect(try h.stored().isEmpty)
    }

    /// A folder laid out like an extension of VS Code: package.json names the theme's file, whose paths are
    /// relative to itself
    private func theme(in parent: TempDir) throws {
        struct Folder {
            let parent: TempDir
            func file(_ name: String, _ content: String) throws { try parent.file("theme/" + name, content) }
            func file(_ name: String, _ data: Data) throws { try parent.file("theme/" + name, data) }
        }
        let dir = Folder(parent: parent)
        try dir.file("package.json", #"{"contributes":{"iconThemes":[{"id":"t","label":"Test Theme","path":"./dist/theme.json"}]}}"#)
        try dir.file("icons/python.svg", svg("blue"))
        try dir.file("icons/python_light.svg", svg("navy"))
        try dir.file("icons/test.svg", svg("teal"))
        try dir.file("icons/file.svg", svg("gray"))
        try dir.file("icons/folder.svg", svg("gold"))
        try dir.file("icons/folder-open.svg", svg("yellow"))
        try dir.file("icons/folder-root-open.svg", svg("white"))
        try dir.file("icons/folder-src.svg", svg("green"))
        try dir.file("icons/folder-src-open.svg", svg("lime"))
        try dir.file("icons/notes.txt", "not an image")
        try dir.file("icons/big.svg", Data(count: IconStore.imageLimit + 1))
        try dir.file("dist/theme.json", """
        {"iconDefinitions": {
            "python": {"iconPath": "./../icons/python.svg"}, "python_light": {"iconPath": "./../icons/python_light.svg"},
            "test": {"iconPath": "./../icons/test.svg"}, "file": {"iconPath": "./../icons/file.svg"},
            "folder": {"iconPath": "./../icons/folder.svg"}, "folder-open": {"iconPath": "./../icons/folder-open.svg"},
            "folder-root-open": {"iconPath": "./../icons/folder-root-open.svg"},
            "folder-src": {"iconPath": "./../icons/folder-src.svg"}, "folder-src-open": {"iconPath": "./../icons/folder-src-open.svg"},
            "outside": {"iconPath": "./../../outside.svg"}, "linked": {"iconPath": "./../icons/linked.svg"},
            "text": {"iconPath": "./../icons/notes.txt"}, "big": {"iconPath": "./../icons/big.svg"},
            "gone": {"iconPath": "./../icons/gone.svg"}, "glyph": {"fontCharacter": "\\\\E001"}},
         "file": "file", "folder": "folder", "folderExpanded": "folder-open", "rootFolderExpanded": "folder-root-open",
         "fileExtensions": {"py": "python", "PYW": "python", "test.py": "test", "out": "outside", "lnk": "linked",
                            "txt": "text", "big": "big", "gone": "gone", "glyph": "glyph", "none": "undefined"},
         "fileNames": {"Pipfile": "python", ".config/python": "python"},
         "folderNames": {"src": "folder-src", "github/workflows": "folder-src"},
         "folderNamesExpanded": {"src": "folder-src-open"},
         "languageIds": {"python": "python"},
         "light": {"fileExtensions": {"py": "python_light"}}}
        """)
    }

    @Test func anIconThemeOfVSCodeIsReadAsASet() throws {
        let h = Harness()
        try theme(in: h.source)
        // An image outside the chosen folder, by its path or through a link, is not taken
        try h.source.file("outside.svg", svg("red"))
        try h.source.link("theme/icons/linked.svg", to: h.source.path("outside.svg").path)

        let outcome = h.store.importPack(from: h.source.path("theme"))
        #expect(outcome.failure == nil)
        // The file outside (named by its path and through the link: one file), the text, the big one, the
        // missing one
        #expect(outcome.skipped == 4)
        let index = outcome.index
        let pack = try #require(index.pack)
        #expect(pack.name == "Test Theme")
        #expect(pack.images.count == 9)
        #expect(try h.stored().count == 9)
        #expect(Set(pack.base.extensions.keys) == ["py", "pyw", "test.py"])
        #expect(Set(pack.base.names.keys) == ["pipfile"])
        #expect(Set(pack.base.folders.keys) == ["src"])

        func content(_ stored: String?) throws -> String {
            String(decoding: try Data(contentsOf: h.store.url(of: try #require(stored))), as: UTF8.self)
        }
        #expect(try content(index.file(named: "main.py", light: false)) == svg("blue"))
        #expect(try content(index.file(named: "main.py", light: true)) == svg("navy"))
        #expect(try content(index.file(named: "main.PYW", light: true)) == svg("blue"))
        #expect(try content(index.file(named: "parser.test.py", light: false)) == svg("teal"))
        #expect(try content(index.file(named: "pipfile", light: false)) == svg("blue"))
        #expect(try content(index.file(named: "secret.out", light: false)) == svg("gray"))
        #expect(try content(index.folder(named: "src", open: false, light: false)) == svg("green"))
        #expect(try content(index.folder(named: "src", open: true, light: false)) == svg("lime"))
        #expect(try content(index.folder(named: "lib", open: false, light: false)) == svg("gold"))
        #expect(try content(index.folder(named: "lib", open: true, light: false)) == svg("yellow"))
        #expect(try content(index.folder(named: "x", open: true, root: true, light: false)) == svg("white"))
        // The set stays when the folder it came from is gone, and reads the same at the next launch
        try FileManager.default.removeItem(at: h.source.path("theme"))
        #expect(h.store.load() == index)
        #expect(try content(h.store.load().file(named: "main.py", light: false)) == svg("blue"))
    }

    @Test func aNewSetReplacesTheOneBeforeAndLeavesTheUsersOwnChoices() throws {
        let h = Harness()
        try theme(in: h.source)
        let mine = try h.source.file("mine.svg", svg("pink"))
        _ = h.store.add(.fileExtension, "py", image: mine)
        _ = h.store.importPack(from: h.source.path("theme"))
        #expect(try h.stored().count == 10)

        let second = try TempDir()
        try second.file("rb.svg", svg("crimson"))
        let outcome = h.store.importPack(from: second.url)
        #expect(outcome.index.pack?.name == second.url.lastPathComponent)
        #expect(outcome.index.rules.count == 1)
        #expect(try h.stored().count == 2)
        #expect(outcome.index.file(named: "main.py", light: false) == outcome.index.rules.first?.image)

        // A folder without images changes nothing
        let empty = try TempDir()
        try empty.file("readme.md", "nothing here")
        let failed = h.store.importPack(from: empty.url)
        #expect(failed.failure == .noIcons)
        #expect(failed.index == outcome.index)
        #expect(try h.stored().count == 2)

        let removed = h.store.removePack()
        #expect(removed.index.pack == nil)
        #expect(removed.index.rules.count == 1)
        #expect(try h.stored().count == 1)
    }

    @Test func aFolderOfImagesNamedAfterWhatTheyStandForIsReadAsASet() throws {
        let h = Harness()
        try h.source.file("py.svg", svg("blue"))
        try h.source.file("py_light.svg", svg("navy"))
        try h.source.file("Dockerfile.png", Data([1, 2, 3]))
        try h.source.file("folder-src.svg", svg("green"))
        try h.source.file("folder-src-open.svg", svg("lime"))
        try h.source.file("folder-open.svg", svg("yellow"))
        try h.source.file("folder.svg", svg("gold"))
        try h.source.file("file.svg", svg("gray"))
        try h.source.file("notes.txt", "not an image")
        try h.source.file("deeper/rb.svg", svg("red"))
        let outcome = h.store.importPack(from: h.source.url)
        #expect(outcome.failure == nil)
        let index = outcome.index
        func content(_ stored: String?) throws -> Data { try Data(contentsOf: h.store.url(of: try #require(stored))) }
        #expect(try content(index.file(named: "main.py", light: false)) == Data(svg("blue").utf8))
        #expect(try content(index.file(named: "main.py", light: true)) == Data(svg("navy").utf8))
        // A name stands for the extension and for the file of that name
        #expect(try content(index.file(named: "Dockerfile", light: false)) == Data([1, 2, 3]))
        #expect(try content(index.file(named: "web.dockerfile", light: false)) == Data([1, 2, 3]))
        #expect(try content(index.folder(named: "src", open: false, light: false)) == Data(svg("green").utf8))
        #expect(try content(index.folder(named: "src", open: true, light: false)) == Data(svg("lime").utf8))
        #expect(try content(index.folder(named: "lib", open: true, light: false)) == Data(svg("yellow").utf8))
        #expect(try content(index.folder(named: "lib", open: false, light: false)) == Data(svg("gold").utf8))
        // Only the folder itself is read, not the folders in it
        #expect(try content(index.file(named: "main.rb", light: false)) == Data(svg("gray").utf8))
    }
}

@MainActor
@Suite struct IconLibraryTests {
    @MainActor private final class Harness {
        let vault = try! TempDir()
        let source = try! TempDir()
        let works = Gate<Void>()
        let draws = Gate<IconBitmap.Drawn?>()
        let drawn = Drawn()
        let library: IconLibrary
        let store: IconStore

        @MainActor final class Drawn { var urls: [URL] = [] }

        init(cache: IconCache? = nil) {
            store = IconStore(directory: vault.path("Icons"))
            var environment = IconLibrary.Environment()
            let works = works, draws = draws, drawn = drawn
            environment.work = { change in
                await works.wait()
                return change()
            }
            environment.draw = { url in
                drawn.urls.append(url)
                return await draws.wait()
            }
            library = IconLibrary(store: store, cache: cache, environment: environment)
        }
    }

    private func isOwn(_ shown: IconLibrary.Shown) -> Bool { if case .own = shown { true } else { false } }
    private func isPending(_ shown: IconLibrary.Shown) -> Bool { if case .pending = shown { true } else { false } }
    private func isImage(_ shown: IconLibrary.Shown) -> Bool { if case .image = shown { true } else { false } }

    @Test func theAppsOwnIconsShowUntilTheIndexAndTheImageHaveArrived() async throws {
        let h = Harness()
        let image = try h.source.file("py.svg", svg("blue"))
        #expect(h.store.add(.fileExtension, "py", image: image).failure == nil)
        h.library.load()
        #expect(h.library.isBusy)
        #expect(isOwn(h.library.file("main.py", light: false)))
        try await drain { h.works.arrivals == 1 }
        h.works.release(0)
        try await drain { !h.library.isBusy }
        // Known now, and read when the first row asks: until then nothing shows, not another icon
        #expect(isPending(h.library.file("main.py", light: false)))
        #expect(isPending(h.library.file("other.py", light: false)))
        try await drain { h.draws.arrivals == 1 }
        await drain()
        // One image is read once however many rows show it
        #expect(h.draws.arrivals == 1)
        #expect(h.drawn.urls == [h.store.url(of: try #require(h.library.index.rules.first?.image))])
        h.draws.release(0, IconBitmap.draw(image, program: builtProgram))
        try await drain { self.isImage(h.library.file("main.py", light: false)) }
        #expect(isOwn(h.library.file("main.rb", light: false)))
    }

    @Test func anImageThatCannotBeDrawnLeavesTheAppsOwnIcon() async throws {
        let h = Harness()
        #expect(h.store.add(.folderName, "src", image: try h.source.file("broken.svg", "not an image")).failure == nil)
        h.library.load()
        try await drain { h.works.arrivals == 1 }
        h.works.release(0)
        try await drain { !h.library.isBusy }
        #expect(isPending(h.library.folder("src", open: false, root: false, light: false)))
        try await drain { h.draws.arrivals == 1 }
        h.draws.release(0, nil)
        try await drain { self.isOwn(h.library.folder("src", open: false, root: false, light: false)) }
    }

    @Test func changesAreMadeInTheOrderTheyWereAskedFor() async throws {
        let h = Harness()
        let image = try h.source.file("py.svg", svg("blue"))
        h.library.add(.fileExtension, "py", image: image)
        h.library.add(.fileExtension, "", image: image)
        h.library.remove(IconIndex.Rule(kind: .fileExtension, name: "py", image: ""))
        // The second waits for the first, so that the gate sees one at a time
        try await drain { h.works.arrivals == 1 }
        h.works.release(0)
        try await drain { h.works.arrivals == 2 }
        #expect(h.library.index.rules.map(\.name) == ["py"])
        #expect(h.library.failure == nil)
        h.works.release(1)
        try await drain { h.works.arrivals == 3 }
        // What could not be done is said, and the index is as it was
        #expect(h.library.failure == .invalidName)
        #expect(h.library.index.rules.map(\.name) == ["py"])
        h.works.release(2)
        try await drain { !h.library.isBusy }
        #expect(h.library.index.isEmpty)
        #expect(h.library.failure == nil)
        #expect(h.store.load().isEmpty)
    }

    @Test func withoutAStoreThereAreOnlyTheAppsOwnIcons() async {
        let library = IconLibrary(store: nil)
        library.load()
        library.importPack(from: URL(fileURLWithPath: "/nowhere"))
        #expect(!library.isBusy)
        #expect(isOwn(library.file("main.py", light: false)))
    }

    /// Drawing an SVG takes a process of its own, a few hundredths of a second for every image: once is enough
    @Test func anImageThatWasDrawnIsReadFromTheCacheInTheNextLaunch() async throws {
        let vault = try TempDir(), source = try TempDir(), caches = try TempDir()
        let store = IconStore(directory: vault.path("Icons"))
        #expect(store.add(.fileExtension, "py", image: try source.file("py.svg", svg("blue"))).failure == nil)
        let picture = try #require(IconBitmap.draw(source.path("py.svg"), program: builtProgram))
        var draws = 0
        for _ in 1...2 {
            var environment = IconLibrary.Environment()
            environment.work = { $0() }
            environment.draw = { _ in
                draws += 1
                return (picture.image, true)
            }
            let library = IconLibrary(store: store, cache: IconCache(directory: caches.url, stamp: "one"), environment: environment)
            library.load()
            try await drain { self.isImage(library.file("main.py", light: false)) }
            let stored = try #require(library.index.rules.first?.image)
            try await settle { library.builtIn.kept(stored, scale: 2) != nil } // written away from the main thread
        }
        #expect(draws == 1)
    }

    /// A damaged image may look like anything. What was drawn from it is not kept, also when the image was chosen again,
    /// and so written again, before the drawing was done.
    @Test func whatWasDrawnFromADamagedImageIsNotKept() async throws {
        let source = try TempDir(), caches = try TempDir()
        let h = Harness(cache: IconCache(directory: caches.url, stamp: "one"))
        let image = try source.file("py.svg", svg("blue"))
        #expect(h.store.add(.fileExtension, "py", image: image).failure == nil)
        #expect(h.store.add(.fileExtension, "rb", image: try source.file("rb.svg", svg("green"))).failure == nil)
        h.library.load()
        try await drain { h.works.arrivals == 1 }
        h.works.release(0)
        try await drain { !h.library.isBusy }
        let damaged = try #require(h.library.index.file(named: "a.py", light: false))
        let intact = try #require(h.library.index.file(named: "a.rb", light: false))

        try Data(svg("red").utf8).write(to: h.store.url(of: damaged))
        #expect(isPending(h.library.file("a.py", light: false)))
        try await drain { h.draws.arrivals == 1 }
        let drawn = IconBitmap.draw(h.store.url(of: damaged), program: builtProgram)
        #expect(h.store.add(.fileExtension, "py", image: image).failure == nil)
        #expect(try Data(contentsOf: h.store.url(of: damaged)) == Data(contentsOf: image))
        #expect(drawn?.isIntact == false)
        h.draws.release(0, drawn)
        try await drain { self.isImage(h.library.file("a.py", light: false)) }

        #expect(isPending(h.library.file("a.rb", light: false)))
        try await drain { h.draws.arrivals == 2 }
        h.draws.release(1, IconBitmap.draw(h.store.url(of: intact), program: builtProgram))
        // The other one came later: when it has been written, the damaged one has had its time, too
        try await settle { h.library.builtIn.kept(intact, scale: 2) != nil }
        #expect(h.library.builtIn.kept(damaged, scale: 2) == nil)
    }
}

@Suite struct IconBitmapTests {
    @Test func aStoredImageIsDrawnAtTheSizeOfAnIcon() throws {
        let dir = try TempDir()
        let image = try #require(IconBitmap.draw(try dir.file("a.svg", svg("red")), program: builtProgram)).image
        #expect(image.width == 32)
        #expect(image.height == 32)
        // Not an empty bitmap: the middle is red
        let data = try #require(image.dataProvider?.data as Data?)
        let middle = (16 * image.bytesPerRow) + 16 * 4
        #expect(data[middle] > 200)
        #expect(data[middle + 1] < 50)
        #expect(data[middle + 3] == 255)
        // A wide image keeps its proportions: above and below it nothing is drawn
        let wide = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 32 8\"><rect width=\"32\" height=\"8\" fill=\"red\"/></svg>"
        let fitted = try #require(IconBitmap.draw(try dir.file("wide.svg", wide), program: builtProgram)).image
        let pixels = try #require(fitted.dataProvider?.data as Data?)
        #expect(pixels[2 * fitted.bytesPerRow + 16 * 4 + 3] == 0)
        #expect(pixels[16 * fitted.bytesPerRow + 16 * 4 + 3] == 255)

        #expect(IconBitmap.draw(try dir.file("broken.svg", "not an image"), program: builtProgram) == nil)
        #expect(IconBitmap.draw(dir.path("missing.svg"), program: builtProgram) == nil)
        // Nothing is drawn in this process, a PNG no more than an SVG
        let png = try #require(SVGDrawer.picture(of: Data(svg("red").utf8), program: builtProgram))
        #expect(IconBitmap.draw(try dir.file("a.png", png), program: builtProgram) != nil)
        #expect(IconBitmap.draw(dir.path("a.png"), program: nil) == nil)
        #expect(IconBitmap.draw(dir.path("a.svg"), program: nil) == nil)
    }

    /// A set of icons can be from anybody. One like this would take the app with it at every launch, also under a name that
    /// is not its own.
    @Test(arguments: ["a.svg", "a.png"]) func anIconThatTakesTooMuchIsGivenUp(name: String) throws {
        let dir = try TempDir()
        #expect(IconBitmap.draw(try dir.file(name, endlessSVG), program: builtProgram) == nil)
    }
}
