import AppKit
import Testing
@testable import TamuCode

@Suite struct FileIconTests {
    @Test func theIconFollowsTheNameThenTheExtension() {
        #expect(FileIconStyle.of("main.swift").glyph == .symbol("swift"))
        #expect(FileIconStyle.of("index.JS") == FileIconStyle(glyph: .logo(.javascript), tint: .brand(.javascript)))
        #expect(FileIconStyle.of("app.d.ts") == FileIconStyle(glyph: .letters("TS"), tint: .brand(.typescript)))
        #expect(FileIconStyle.of("index.php").glyph == .logo(.php))
        #expect(FileIconStyle.of("archive.tar.gz").glyph == .symbol("archivebox"))
        // The whole name wins over the extension
        #expect(FileIconStyle.of("package-lock.json").glyph == .symbol("lock"))
        #expect(FileIconStyle.of("package.json").glyph == .logo(.node))
        #expect(FileIconStyle.of("data.json").glyph == .symbol("curlybraces"))
        #expect(FileIconStyle.of("Makefile.inc") == FileIconStyle.of("Makefile"))
        #expect(FileIconStyle.of("Makefile.PL.example") == FileIconStyle.of("a.pl"))
        #expect(FileIconStyle.of("Dockerfile.md.example") == FileIconStyle.of("a.md"))
        for name in ["license.css", "README.sql", "readme.json", "LICENSE.go"] {
            #expect(FileIconStyle.of(name) == FileIconStyle.of("a." + name.split(separator: ".")[1]), "\(name)")
        }
        for name in ["README", "README.md", "README.ja.md", "readme.txt", "README.rst", "README.html", "README.ja"] { #expect(FileIconStyle.of(name) == FileIconStyle.of("README"), "\(name)") }
        for name in ["LICENSE-MIT", "LICENSE.md", "LICENSE.BSD-3", "LICENCE.txt"] { #expect(FileIconStyle.of(name) == FileIconStyle.of("LICENSE"), "\(name)") }
        // Go looks for the ending in lower case
        #expect(FileIconStyle.of("parser_TEST.go") == FileIconStyle.of("parser.go"))
        #expect(FileIconStyle.of("Jenkinsfile.php") == FileIconStyle.of("Jenkinsfile"))
        for name in ["Dockerfile", "dockerfile.php", "Dockerfile.dev", "docker-compose.yml", "compose.override.yaml"] {
            #expect(FileIconStyle.of(name).glyph == .symbol("shippingbox"), "\(name)")
        }
        #expect(FileIconStyle.of("README.ja.md").glyph == .symbol("info.circle"))
        #expect(FileIconStyle.of("LICENSE").glyph == .symbol("checkmark.seal"))
        #expect(FileIconStyle.of("LICENSE-MIT").glyph == .symbol("checkmark.seal"))
        #expect(FileIconStyle.of("LICENSE.ja.md").glyph == .symbol("checkmark.seal"))
        // Not every name that begins like one of these
        for name in ["compose.ts", "LicensePlate.kt", "license.go", "ReadmeView.swift", "dockerfileParser.ts"] {
            #expect(FileIconStyle.of(name) == FileIconStyle.of("a." + (name.split(separator: ".").last ?? "")), "\(name)")
        }
        #expect(FileIconStyle.of("compose.test.ts").glyph == .symbol("flask"))
        #expect(FileIconStyle.of("LicenseTests.swift").glyph == .symbol("flask"))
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
        #expect(FolderStyle.of(".claude") == FolderStyle(tint: .brand(.claude), badge: .symbol("sparkles")))
        #expect(FolderStyle.of(".cursor") == FolderStyle(tint: .purple, badge: .symbol("sparkles")))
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
        // What is written for an assistant has one sign, whichever assistant: no company's mark is drawn. The color is
        // that of the assistant.
        #expect(FileIconStyle.of("CLAUDE.md") == FileIconStyle(glyph: .symbol("sparkles"), tint: .brand(.claude)))
        #expect(FileIconStyle.of("GEMINI.md") == FileIconStyle(glyph: .symbol("sparkles"), tint: .brand(.gemini)))
        #expect(FileIconStyle.of("copilot-instructions.md").glyph == .symbol("sparkles"))
        // Only the whole name: another Markdown file keeps its own icon
        #expect(FileIconStyle.of("claude-notes.md").glyph == .logo(.markdown))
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

    /// A test is told by the names the tools of its language go by, and has the color of the language
    @Test func aTestIsToldByItsName() {
        let tests: [(String, Brand)] = [
            ("parser.test.ts", .typescript), ("App.test.tsx", .typescript), ("App.spec.jsx", .react), ("app.e2e-spec.ts", .typescript),
            ("parser.spec.js", .javascript), ("parser-test.js", .javascript), ("setupTests.ts", .typescript), ("parser_test.go", .go),
            ("test_parser.py", .python), ("parser_test.py", .python), ("tests.py", .python), ("UserTest.php", .php), ("LoginCest.php", .php),
            ("TestCase.php", .php), ("user_spec.rb", .ruby), ("spec_helper.rb", .ruby), ("ParserTests.swift", .swift), ("ParserTest.java", .java),
            ("ParserTest.kt", .kotlin), ("ParserSpec.scala", .scala), ("ParserTests.cs", .csharp), ("parser_test.dart", .dart),
            ("parser_test.exs", .elixir), ("parser_unittest.cc", .cpp), ("login.feature", .cucumber),
        ]
        for (name, brand) in tests { #expect(FileIconStyle.of(name) == FileIconStyle(glyph: .symbol("flask"), tint: .brand(brand)), "\(name)") }
        // Not every name that has those letters in it, and not what only goes with the tests
        for name in ["latest.ts", "Latest.php", "contest.py", "attest.go", "Tester.php", "testing.ts", "Inspector.rb"] {
            #expect(FileIconStyle.of(name).glyph == FileIconStyle.of("a." + (name.split(separator: ".").last ?? "")).glyph, "\(name)")
        }
        #expect(FileIconStyle.of("test_data.json").glyph == .symbol("curlybraces"))
        for name in ["data_test.json", "notes.test.md", "tsconfig.spec.json", "test_helper.go", "UserTest.go", "test_a.go"] {
            #expect(FileIconStyle.of(name).glyph != .symbol("flask"), "\(name)")
        }
        #expect(FileIconStyle.of("Button.stories.tsx").glyph == .logo(.storybook))
        #expect(FileIconStyle.of("login.cy.ts").glyph == .logo(.cypress))
    }

    /// JSX and TypeScript with JSX are told from plain JavaScript and TypeScript, and from each other
    @Test func filesWithReactInThemAreToldApart() {
        let styles = ["a.js", "a.jsx", "a.ts", "a.tsx"].map { FileIconStyle.of($0) }
        #expect(styles[1] == FileIconStyle(glyph: .symbol("atom"), tint: .brand(.react)))
        #expect(styles[3] == FileIconStyle(glyph: .symbol("atom"), tint: .brand(.typescript)))
        #expect(Set(styles.map { "\($0)" }).count == 4)
    }

    /// The configuration of a web server is told by its name, or by the folder it is in when the name says nothing
    @Test func aServersConfigurationIsToldByItsNameAndItsFolder() {
        let nginx = FileIconStyle(glyph: .letters("NX"), tint: .brand(.nginx)), apache = FileIconStyle(glyph: .letters("AP"), tint: .brand(.apache))
        #expect(FileIconStyle.of("nginx.conf") == nginx)
        #expect(FileIconStyle.of("nginx.conf.template") == nginx)
        #expect(FileIconStyle.of("default.conf", path: "/p/docker/nginx/conf.d/default.conf") == nginx)
        #expect(FileIconStyle.of("default.conf", path: "/p/docker/default.conf").glyph == .symbol("gearshape"))
        #expect(FileIconStyle.of(".htaccess") == apache)
        #expect(FileIconStyle.of("httpd.conf") == apache)
        #expect(FileIconStyle.of("site.conf", path: "/p/apache2/sites-available/site.conf") == apache)
        // What else is in such a folder is not the server's
        #expect(FileIconStyle.of("index.html", path: "/p/nginx/html/index.html").glyph == .logo(.html5))
        #expect(FileIconStyle.of("nginx.yaml").glyph == .symbol("list.bullet.indent"))
    }

    /// What a file is for comes before the language it is written in, and a tool's settings are told by
    /// their name
    @Test func aConfigurationAndAToolsSettingsAreToldByTheirNames() {
        #expect(FileIconStyle.of("vite.config.js").glyph == .logo(.vite))
        #expect(FileIconStyle.of("jest.setup.ts").glyph == .logo(.jest))
        #expect(FileIconStyle.of("tailwind.config.ts") == FileIconStyle(glyph: .symbol("gearshape"), tint: .brand(.tailwind)))
        #expect(FileIconStyle.of("some.config.js") == FileIconStyle(glyph: .symbol("gearshape"), tint: .blue))
        #expect(FileIconStyle.of(".eslintrc").glyph == .logo(.eslint))
        #expect(FileIconStyle.of(".prettierrc.json").glyph == .logo(.prettier))
        #expect(FileIconStyle.of(".foorc").glyph == .symbol("gearshape"))
        // Not every name that has those letters in it
        #expect(FileIconStyle.of("src.json").glyph == .symbol("curlybraces"))
        #expect(FileIconStyle.of(".circleci.yml").glyph == .symbol("list.bullet.indent"))
        #expect(FileIconStyle.of("yarn.lock").glyph == .symbol("lock"))
        #expect(FileIconStyle.of("notes.ipynb").glyph == .logo(.jupyter))
        // The settings a sample is for
        #expect(FileIconStyle.of("phpunit.xml.dist") == FileIconStyle.of("phpunit.xml"))
        // The tables are looked up with the lowercased name, so a key with a capital would never match
        #expect(FileIconStyle.byName.keys.allSatisfy { $0 == $0.lowercased() })
        #expect(FileIconStyle.byExtension.keys.allSatisfy { $0 == $0.lowercased() })
    }

    @Test func everySymbolExistsOnThisSystem() {
        let styles = Array(FileIconStyle.byName.values) + Array(FileIconStyle.byExtension.values) + Array(FileIconStyle.byTool.values)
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
        var icons = Set((FileIconStyle.byName.keys + FileIconStyle.byExtension.keys.map { "a.\($0)" } + ["x"]).map { BuiltInIcon.file($0) })
        for name in FolderStyle.byName.keys + ["x"] {
            icons.formUnion([.folder(name, isOpen: false), .folder(name, isOpen: true)])
        }
        for icon in icons {
            // A logo has colors of its own
            if case .file(.logo) = icon.kind { continue }
            let color = theme.color(of: icon).resolve(in: .init())
            let wanted = [color.red, color.green, color.blue].map { Int(($0 * 255).rounded()) }
            // Some pixel is covered whole and has the color of the icon's family
            #expect(try pixels(draw(icon)).contains { pixel in
                pixel[3] == 255 && zip(pixel, wanted).allSatisfy { abs(Int($0) - $1) <= 2 }
            }, "\(icon)")
        }
    }

    /// Every logo is among the packed ones and is drawn, large enough to be seen, in both modes
    @Test func everyLogoIsDrawn() throws {
        for logo in Logo.allCases {
            for light in [true, false] {
                let icon = BuiltInIcon(kind: .file(.logo(logo)), tint: .gray).shown(light: light)
                #expect(try pixels(draw(icon)).count { $0[3] > 100 } > 120, "\(logo) \(light)")
            }
        }
    }

    /// A dark logo has another drawing in dark mode, where it could not be seen
    @Test func aDarkLogoIsLightInDarkMode() throws {
        func brightness(_ icon: BuiltInIcon) throws -> Int {
            let opaque = try pixels(draw(icon)).filter { $0[3] == 255 }
            return opaque.reduce(0) { $0 + Int($1[0]) + Int($1[1]) + Int($1[2]) } / (3 * max(opaque.count, 1))
        }
        let rust = BuiltInIcon.file("main.rs")
        #expect(rust.shown(light: true) == rust)
        #expect(try brightness(rust.shown(light: true)) < 60)
        #expect(try brightness(rust.shown(light: false)) > 200)
        // The others are the same in both
        #expect(BuiltInIcon.file("main.py").shown(light: false) == .file("main.py"))
    }

    /// The packed logos are those of `design/logos`: `scripts/make-logos.sh` has to be run after a change there
    @Test func thePackedLogosAreThoseOfTheDesignFolder() throws {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../design/logos")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "svg" }
        let packed = try (#require(Data(base64Encoded: LogoData.packed)) as NSData).decompressed(using: .lzfse) as Data
        let lines = String(decoding: packed, as: UTF8.self).split(separator: "\n").map(String.init)
        #expect(try lines.sorted() == files.map { try $0.deletingPathExtension().lastPathComponent + " " + String(contentsOf: $0, encoding: .utf8) }.sorted())
        let names = Logo.allCases.map(\.rawValue) + Logo.allCases.filter(\.hasDarkVersion).map { $0.rawValue + "~dark" }
        #expect(Set(names) == Set(lines.map { String($0.prefix { $0 != " " }) }))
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

/// The licenses of most logos ask for a notice wherever they go: in the sources and in the app
@Suite struct LogoNoticeTests {
    private func file(_ path: String) throws -> String {
        try String(contentsOf: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../" + path), encoding: .utf8)
    }

    @Test func everyLogoIsInTheListWithItsTerms() throws {
        let list = try file("design/logos/README.md")
        let rows = list.split(separator: "\n").filter { $0.hasPrefix("| `") }.map { $0.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) } }
        func names(_ text: String) -> [String] { text.matches(of: /`([^`]+)`/).map { String($0.1) } }
        #expect(rows.flatMap { names($0[0]) }.sorted() == Logo.allCases.map(\.rawValue).sorted())
        // Each that is under the MIT license, its own or that of the copy, has its copyright in the notice
        let notice = try #require(list.components(separatedBy: "## MIT License\n").last?.components(separatedBy: "\n## ").first)
        let noticed = Set(notice.split(separator: "\n").filter { $0.hasPrefix("- `") && $0.contains("opyright") }.flatMap { names(String($0)) })
        for row in rows where row[2].hasPrefix("MIT") { #expect(noticed.isSuperset(of: names(row[0])), "\(row[0])") }
        for row in rows where row[1].hasPrefix("Devicon,") || row[1] == "Devicon" { #expect(!noticed.isDisjoint(with: names(row[0])), "\(row[0])") }
        #expect(notice.contains("The above copyright notice and this permission notice shall be included"))
        // What the owners' files say. A row that says less would leave out a notice.
        for (license, logos) in ["CC BY-SA 4.0": "fsharp php pytest r svg zig", "CC BY-SA 2.5": "ruby", "CC BY 3.0": "go html5", "CC BY 4.0": "angular fsharp go godot nix perl rust solidity yarn",
                                 "Apache-2.0": "erlang gleam kotlin", "BSD 3-Clause": "jupyter", "Free Art License 1.3": "bash"] {
            for logo in logos.split(separator: " ") {
                #expect(rows.first { names($0[0]).contains(String(logo)) }?[2].contains("[" + license + "](") == true, "\(logo)")
            }
        }
        #expect(list.contains("Copyright (c) 2016-2017 Vasily Kuznetsov and others"))
        // A Creative Commons license is named with its version and its address
        for row in rows where row[2].contains("CC BY") { #expect(row[2].contains(/\[CC BY(-SA)? \d\.\d\]\(https:\/\/creativecommons\.org\/licenses\//), "\(row[0])") }
    }

    @Test func theAppCarriesTheList() throws {
        let script = try file("scripts/bundle.sh")
        #expect(script.contains("cp design/logos/README.md \"$APP/Contents/Resources/"))
        #expect(script.contains("cp LICENSE \"$APP/Contents/Resources/"))
        #expect(script.contains("cp design/logos/Apache-2.0.txt \"$APP/Contents/Resources/"))
        #expect(try file("design/logos/Apache-2.0.txt").contains("Version 2.0, January 2004"))
    }
}
