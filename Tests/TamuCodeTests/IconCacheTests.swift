import AppKit
import Testing
import TamuCore
@testable import TamuCode

/// The app's own icons kept on disk from one launch to the next
@MainActor
@Suite struct IconCacheTests {
    private let dir = try! TempDir()
    private let theme = Theme.provisional

    private func cache(_ stamp: String = "one") -> IconCache { IconCache(directory: dir.path("BuiltInIcons"), stamp: stamp) }

    /// The icons of one launch, which writes at once
    private func launch(_ cache: IconCache) -> BuiltInIconImages { BuiltInIconImages(cache: cache) { $0() } }

    private func pixels(_ images: BuiltInIconImages, _ icon: BuiltInIcon, scale: CGFloat = 2) throws -> Data {
        let image = try #require(images.image(icon, theme: theme, scale: scale))
        return try #require(IconBitmap.pixels(image))
    }

    /// The only file of a cache with one icon in it
    private func onlyFile(_ cache: IconCache) throws -> URL {
        let names = try FileManager.default.contentsOfDirectory(atPath: cache.folder.path)
        #expect(names.count == 1)
        let name = try #require(names.first)
        return cache.folder.appendingPathComponent(name)
    }

    @Test func anIconIsDrawnInOneLaunchAndReadInTheNext() throws {
        let drawn = try pixels(launch(cache()), .file("main.swift"))
        #expect(try pixels(launch(cache()), .file("main.swift")) == drawn)
        // It is the file that shows, not another drawing: with other pixels in it those show
        let red = Data((0..<32 * 32).flatMap { _ in [255, 0, 0, 255] as [UInt8] })
        try red.write(to: onlyFile(cache()))
        #expect(try pixels(launch(cache()), .file("main.swift")) == red)
    }

    /// Two icons that look different must not share a file
    @Test func everyIconColorAndScaleHasAFileOfItsOwn() throws {
        var icons = Set((FileIconStyle.byName.keys + FileIconStyle.byExtension.keys.map { "a.\($0)" } + ["x"]).map { BuiltInIcon.file($0) })
        for name in FolderStyle.byName.keys + ["x"] {
            icons.formUnion([.folder(name, isOpen: false), .folder(name, isOpen: true)])
        }
        // A few logos have another drawing in dark mode
        let light = icons.count
        icons.formUnion(icons.map { $0.shown(light: false) })
        #expect(icons.count > light)
        let images = launch(cache())
        for icon in icons { _ = try pixels(images, icon) }
        func count() throws -> Int { try FileManager.default.contentsOfDirectory(atPath: cache().folder.path).count }
        #expect(try count() == icons.count)
        #expect(try pixels(images, .file("main.swift"), scale: 1).count == 16 * 16 * 4)
        #expect(try count() == icons.count + 1)
        var other = theme
        other.folder = .black
        _ = images.image(.folder("x", isOpen: false), theme: other, scale: 2)
        #expect(try count() == icons.count + 2)
    }

    @Test func aFileThatIsCutShortOrGoneIsDrawnAndWrittenAgain() throws {
        let drawn = try pixels(launch(cache()), .file("main.swift"))
        let file = try onlyFile(cache())
        try drawn.prefix(100).write(to: file)
        #expect(try pixels(launch(cache()), .file("main.swift")) == drawn)
        #expect(try Data(contentsOf: file) == drawn)
        // The user or the system may empty the Caches folder, while the app runs too
        let images = launch(cache())
        try FileManager.default.removeItem(at: dir.path("BuiltInIcons"))
        #expect(try pixels(images, .file("main.swift")) == drawn)
        #expect(try Data(contentsOf: file) == drawn)
    }

    /// What another version of the app or of the system drew is not shown, and is taken away. Nothing else is.
    @Test func iconsOfAnotherStampAreNotUsedAndGoAway() throws {
        let old = cache("old")
        let drawn = try pixels(launch(old), .file("main.swift"))
        try Data(count: drawn.count).write(to: onlyFile(old))
        // With a name like that of a bitmap's folder: a link, whose files are not the app's, and a file
        let digest = { (digit: String) in String(repeating: digit, count: 64) }
        try dir.file("elsewhere/" + digest("a"), "mine")
        try dir.link("BuiltInIcons/" + digest("b"), to: dir.path("elsewhere").path)
        try dir.file("BuiltInIcons/" + digest("c"), "mine")
        try dir.file("BuiltInIcons/" + digest("d") + "/notes.txt", "mine")
        try dir.file("BuiltInIcons/notes/" + digest("e"), "mine")

        let new = cache("new")
        #expect(try pixels(launch(new), .file("main.swift")) == drawn)
        #expect(!FileManager.default.fileExists(atPath: old.folder.path))
        #expect(try dir.entries("BuiltInIcons") == [new.folder.lastPathComponent, digest("b"), digest("c"), digest("d"), "notes"].sorted())
        #expect(try dir.read("elsewhere/" + digest("a")) == "mine")
        #expect(try dir.read("BuiltInIcons/" + digest("d") + "/notes.txt") == "mine")
        #expect(try dir.read("BuiltInIcons/notes/" + digest("e")) == "mine")
    }

    /// Only what the app itself put there is taken away. With the cache's folder a link to another place,
    /// nothing is taken away there, whatever it is called.
    @Test func nothingIsTakenAwayThroughALinkInThePlaceOfTheCache() throws {
        let old = cache("old")
        _ = try pixels(launch(old), .file("main.swift"))
        try FileManager.default.moveItem(at: dir.path("BuiltInIcons"), to: dir.path("elsewhere"))
        let digest = { (digit: String) in String(repeating: digit, count: 64) }
        try dir.file("elsewhere/" + digest("a") + "/" + digest("b"), "mine")
        let before = try dir.entries("elsewhere")
        try dir.link("BuiltInIcons", to: dir.path("elsewhere").path)

        let new = cache("new")
        _ = try pixels(launch(new), .file("main.swift"))
        #expect(try dir.read("elsewhere/" + digest("a") + "/" + digest("b")) == "mine")
        #expect(try Set(dir.entries("elsewhere")).isSuperset(of: before))
        #expect(try dir.entries("elsewhere/" + old.folder.lastPathComponent).count == 1)
    }

    /// In a folder of icons that is taken away, too, what is not an icon stays: another file, whatever its
    /// name, a link in an icon's place, a folder
    @Test func whatIsNoIconStaysInAFolderThatIsTakenAway() throws {
        let old = cache("old")
        _ = try pixels(launch(old), .file("main.swift"))
        let icon = try onlyFile(old).lastPathComponent
        let folder = "BuiltInIcons/" + old.folder.lastPathComponent
        let digest = { (digit: String) in String(repeating: digit, count: 64) }
        try dir.file("elsewhere.txt", "mine")
        try dir.file(folder + "/" + digest("a"), "mine")
        let named = { (digit: String) in digest(digit) + icon.dropFirst(64) }
        try dir.link(folder + "/" + named("b"), to: dir.path("elsewhere.txt").path)
        try dir.file(folder + "/" + named("c") + "/inside.txt", "mine")

        _ = try pixels(launch(cache("new")), .file("main.swift"))
        #expect(try dir.entries(folder) == [digest("a"), named("b"), named("c")])
        #expect(try dir.read(folder + "/" + digest("a")) == "mine")
        #expect(try dir.read(folder + "/" + named("b")) == "mine")
        #expect(try dir.read(folder + "/" + named("c") + "/inside.txt") == "mine")
    }

    @Test func aFolderThatCannotBeWrittenOnlyMeansDrawingAgain() throws {
        // A file is where the folder would be
        try dir.file("BuiltInIcons", "in the way")
        let drawn = try pixels(launch(cache()), .file("main.swift"))
        #expect(try pixels(BuiltInIconImages(), .file("main.swift")) == drawn)
        #expect(try dir.read("BuiltInIcons") == "in the way")
    }

    @Test func theStampFollowsTheAppTheSystemAndTheLanguage() throws {
        let app = try dir.file("app", "one")
        func stamp(_ system: String = "27.3", _ locale: String = "ja_JP") -> String? {
            IconCache.stamp(executable: app, system: system, locale: locale)
        }
        let first = try #require(stamp())
        #expect(stamp() == first)
        #expect(stamp("27.4") != first)
        #expect(stamp("27.3", "ar_EG") != first)
        // Another build of the same size and version number
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceReferenceDate: 1)], ofItemAtPath: app.path)
        #expect(stamp() != first)
        #expect(IconCache.stamp(executable: dir.path("gone")) == nil)
        #expect(IconCache.stamp(executable: nil) == nil)
    }
}
