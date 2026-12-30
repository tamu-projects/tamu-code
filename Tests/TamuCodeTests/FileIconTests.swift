import AppKit
import Testing
@testable import TamuCode

@Suite struct FileIconTests {
    @Test func theIconFollowsTheNameThenTheExtension() {
        #expect(FileIconStyle.of("main.swift").glyph == .symbol("swift"))
        #expect(FileIconStyle.of("index.JS") == FileIconStyle(glyph: .letters("JS"), tint: .yellow))
        #expect(FileIconStyle.of("app.d.ts") == FileIconStyle(glyph: .letters("TS"), tint: .blue))
        #expect(FileIconStyle.of("archive.tar.gz").glyph == .symbol("archivebox"))
        // The whole name wins over the extension
        #expect(FileIconStyle.of("package-lock.json").glyph == .symbol("lock"))
        #expect(FileIconStyle.of("package.json").glyph == .symbol("curlybraces"))
        #expect(FileIconStyle.of("Dockerfile").glyph == .symbol("shippingbox"))
        #expect(FileIconStyle.of("README.ja.md").glyph == .symbol("info.circle"))
        #expect(FileIconStyle.of("LICENSE").glyph == .symbol("checkmark.seal"))
        #expect(FileIconStyle.of(".env.local").glyph == .symbol("gearshape"))
    }

    @Test func aNameWithoutAKnownExtensionGetsThePlainIcon() {
        #expect(FileIconStyle.of("notes") == .plain)
        #expect(FileIconStyle.of("data.xyz") == .plain)
        // Only a leading dot: that is not an extension
        #expect(FileIconStyle.of(".swift") == .plain)
        #expect(FileIconStyle.of("") == .plain)
    }

    @Test func aWellKnownFolderNameHasItsOwnColorFamily() {
        #expect(FolderStyle.of("src")?.tint == .green)
        #expect(FolderStyle.of("Sources")?.tint == .green)
        #expect(FolderStyle.of("Tests")?.tint == .teal)
        #expect(FolderStyle.of("docs")?.tint == .indigo)
        #expect(FolderStyle.of("node_modules")?.tint == .gray)
        #expect(FolderStyle.of("DerivedData")?.tint == .gray)
        #expect(FolderStyle.of(".claude") == FolderStyle(tint: .purple, badge: .symbol("sparkles")))
        #expect(FolderStyle.of(".claude") == FolderStyle.of(".cursor"))
        #expect(FolderStyle.of(".github") == FolderStyle(tint: .git, badge: .gitGraph))
        // Any other folder takes the theme's plain color
        #expect(FolderStyle.of("Window") == nil)
        #expect(FolderStyle.of("src2") == nil)
        #expect(FolderStyle.of("") == nil)
        // The table is looked up with the lowercased name, so a key with a capital would never match
        #expect(FolderStyle.byName.keys.allSatisfy { $0 == $0.lowercased() })
    }

    @Test func theFilesGitAndTheAssistantsReadCarryTheirSigns() {
        #expect(FileIconStyle.of(".gitignore") == FileIconStyle(glyph: .gitLogo, tint: .git))
        #expect(FileIconStyle.of(".gitattributes").glyph == .gitLogo)
        // What is written for an assistant has one sign, whichever assistant: no company's mark is drawn
        #expect(FileIconStyle.of("CLAUDE.md") == FileIconStyle(glyph: .symbol("sparkles"), tint: .purple))
        #expect(FileIconStyle.of("CLAUDE.md") == FileIconStyle.of("GEMINI.md"))
        #expect(FileIconStyle.of("CLAUDE.md") == FileIconStyle.of("copilot-instructions.md"))
        // Only the whole name: another Markdown file keeps its own icon
        #expect(FileIconStyle.of("claude-notes.md").glyph == .symbol("doc.text"))
        // Whatever the case of the name
        #expect(FileIconStyle.of("AGENTS.md") == FileIconStyle(glyph: .robot, tint: .teal))
        #expect(FileIconStyle.of("agents.md").glyph == .robot)
        #expect(FileIconStyle.of("claude.md").glyph == .symbol("sparkles"))
        #expect(FileIconStyle.of("MAKEFILE").glyph == .symbol("hammer"))
    }

    /// Apple allows some of its symbols only for the Apple product or technology they show (the list comes
    /// with the system). None of them stands for anything else here: the one that is used, the Swift bird,
    /// is on Swift's own files only.
    @Test func noSymbolIsUsedAgainstApplesRestrictions() throws {
        let list = URL(fileURLWithPath: "/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources/symbol_restrictions.strings")
        let restricted = try #require(NSDictionary(contentsOf: list) as? [String: String])
        #expect(restricted["iphone"] != nil)
        var used: [String: [String]] = [:]
        for (name, style) in FileIconStyle.byName.merging(FileIconStyle.byExtension, uniquingKeysWith: { a, _ in a }) {
            if case .symbol(let symbol) = style.glyph, restricted[symbol] != nil { used[symbol, default: []].append(name) }
        }
        for (name, style) in FolderStyle.byName {
            if case .symbol(let symbol) = style.badge, restricted[symbol] != nil { used[symbol, default: []].append(name) }
        }
        #expect(used.mapValues { $0.sorted() } == ["swift": ["playground", "swift", "swiftinterface"]])
    }

    /// What a file is for comes before the language it is written in, and a tool's settings are told by
    /// their name
    @Test func aTestAConfigurationAndAToolsSettingsAreToldByTheirNames() {
        #expect(FileIconStyle.of("parser.test.ts").glyph == .symbol("flask"))
        #expect(FileIconStyle.of("parser.spec.js").glyph == .symbol("flask"))
        #expect(FileIconStyle.of("parser_test.go").glyph == .symbol("flask"))
        #expect(FileIconStyle.of("vite.config.js").glyph == .symbol("gearshape"))
        #expect(FileIconStyle.of(".eslintrc").glyph == .symbol("gearshape"))
        #expect(FileIconStyle.of(".prettierrc.json").glyph == .symbol("gearshape"))
        // Not every name that has those letters in it
        #expect(FileIconStyle.of("latest.ts") == FileIconStyle(glyph: .letters("TS"), tint: .blue))
        #expect(FileIconStyle.of("contest.py").glyph == .symbol("chevron.left.forwardslash.chevron.right"))
        #expect(FileIconStyle.of("src.json").glyph == .symbol("curlybraces"))
        #expect(FileIconStyle.of("yarn.lock").glyph == .symbol("lock"))
        #expect(FileIconStyle.of("notes.ipynb").glyph == .symbol("chart.bar"))
        // The tables are looked up with the lowercased name, so a key with a capital would never match
        #expect(FileIconStyle.byName.keys.allSatisfy { $0 == $0.lowercased() })
        #expect(FileIconStyle.byExtension.keys.allSatisfy { $0 == $0.lowercased() })
    }

    @Test func everySymbolExistsOnThisSystem() {
        let styles = Array(FileIconStyle.byName.values) + Array(FileIconStyle.byExtension.values)
            + [.plain, FileIconStyle.of("README"), FileIconStyle.of("LICENSE"), FileIconStyle.of(".env")]
            // The styles that are decided by the shape of a name, not found in a table
            + [FileIconStyle.of("a.test.ts"), FileIconStyle.of("x.config.js"), FileIconStyle.of(".foorc")]
        for style in styles {
            guard case .symbol(let name) = style.glyph else { continue }
            #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name)")
        }
        for style in FolderStyle.byName.values {
            guard case .symbol(let name) = style.badge else { continue }
            #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name)")
        }
    }
}

/// The app's own icons drawn as bitmaps
@MainActor
@Suite struct BuiltInIconTests {
    private let theme = Theme.provisional

    /// Red, green, blue and alpha of every pixel
    private func pixels(_ image: CGImage) throws -> [[UInt8]] {
        let data = try #require(image.dataProvider?.data as Data?)
        return (0..<image.height).flatMap { y in
            (0..<image.width).map { x in (0..<4).map { data[y * image.bytesPerRow + x * 4 + $0] } }
        }
    }

    private func draw(_ icon: BuiltInIcon, scale: CGFloat = 2) throws -> CGImage {
        try #require(BuiltInIconImages.draw(icon, theme: theme, scale: scale))
    }

    @Test func everyIconIsDrawnInItsColor() throws {
        var icons = Set((FileIconStyle.byName.keys + FileIconStyle.byExtension.keys.map { "a.\($0)" } + ["x"]).map(BuiltInIcon.file))
        for name in FolderStyle.byName.keys + ["x"] {
            icons.formUnion([.folder(name, isOpen: false), .folder(name, isOpen: true)])
        }
        for icon in icons {
            let color = theme.color(of: icon).resolve(in: .init())
            let wanted = [color.red, color.green, color.blue].map { Int(($0 * 255).rounded()) }
            // Some pixel is covered whole and has the color of the icon's family
            #expect(try pixels(draw(icon)).contains { pixel in
                pixel[3] == 255 && zip(pixel, wanted).allSatisfy { abs(Int($0) - $1) <= 2 }
            }, "\(icon)")
        }
    }

    /// Every badge is seen on its folder, and an open folder does not look like a closed one
    @Test func aFolderShowsItsSignAndWhetherItIsOpen() throws {
        let plain = try pixels(draw(BuiltInIcon(kind: .folder(isOpen: false, badge: nil), tint: .green)))
        for badge in Set(FolderStyle.byName.values.map(\.badge)) {
            #expect(try pixels(draw(BuiltInIcon(kind: .folder(isOpen: false, badge: badge), tint: .green))) != plain, "\(badge)")
        }
        #expect(try pixels(draw(BuiltInIcon(kind: .folder(isOpen: true, badge: nil), tint: .green))) != plain)
        // The opened folder at the head of the tree is plain whatever it is called
        #expect(BuiltInIcon.folder("src", isOpen: true, isRoot: true) == .folder("x", isOpen: true))
        #expect(BuiltInIcon.folder("src", isOpen: true) != .folder("x", isOpen: true))
    }

    @Test func anIconIsDrawnOnceForEachScaleAndColor() throws {
        let images = BuiltInIconImages()
        let first = try #require(images.image(.file("main.swift"), theme: theme, scale: 2))
        #expect(first.width == 32)
        #expect(first.height == 32)
        // The same image for another file of the kind, not an equal one
        #expect(images.image(.file("other.swift"), theme: theme, scale: 2) === first)
        #expect(images.image(.file("main.py"), theme: theme, scale: 2) !== first)
        #expect(images.image(.file("main.swift"), theme: theme, scale: 1)?.width == 16)

        let folder = try #require(images.image(.folder("x", isOpen: false), theme: theme, scale: 2))
        var other = theme
        other.folder = .black
        let black = try #require(images.image(.folder("x", isOpen: false), theme: other, scale: 2))
        #expect(try pixels(black) != pixels(folder))
        #expect(images.image(.folder("x", isOpen: false), theme: theme, scale: 2) === folder)
    }
}
