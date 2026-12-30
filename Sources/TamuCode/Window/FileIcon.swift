import SwiftUI

/// The color family of a file's icon. The colors themselves are in `Theme`.
enum FileTint: CaseIterable, Sendable {
    case gray, red, orange, yellow, green, teal, blue, indigo, purple, pink, brown
    /// The color of the Git logo
    case git
}

/// What the icon of a file looks like: a system symbol, a badge of one or two letters or one of the app's own
/// marks, in a color family.
/// Chosen from the file's name alone: a few comparisons and two dictionary lookups per row of the file tree.
/// The tables are made the first time an icon is asked for.
struct FileIconStyle: Equatable, Sendable {
    enum Glyph: Hashable, Sendable {
        case symbol(String)
        /// Letters on a filled square (JS, TS)
        case letters(String)
        /// The Git logo, for the files git reads
        case gitLogo
        /// A robot's head, for the instructions written for coding agents
        case robot
    }

    let glyph: Glyph
    let tint: FileTint

    static let plain = FileIconStyle(glyph: .symbol("doc"), tint: .gray)
    private static let git = FileIconStyle(glyph: .gitLogo, tint: .git)
    // Not blue or violet: a face with two eyes in those colors would bring a chat app's mark to mind
    private static let robot = FileIconStyle(glyph: .robot, tint: .teal)
    private static let test = symbol("flask", .teal)

    private static func symbol(_ name: String, _ tint: FileTint) -> FileIconStyle {
        FileIconStyle(glyph: .symbol(name), tint: tint)
    }

    private static func code(_ tint: FileTint) -> FileIconStyle {
        symbol("chevron.left.forwardslash.chevron.right", tint)
    }

    /// The style for a file name: by the whole name first (whatever its case), then by what the name starts
    /// with or says about the file's purpose, then by extension
    static func of(_ name: String) -> FileIconStyle {
        let lowered = name.lowercased()
        if let style = byName[lowered] { return style }
        if lowered.hasPrefix("readme") { return symbol("info.circle", .blue) }
        if lowered.hasPrefix("license") || lowered.hasPrefix("licence") { return symbol("checkmark.seal", .yellow) }
        if lowered.hasPrefix(".env") { return symbol("gearshape", .yellow) }
        // The settings of a tool, with or without an extension (.eslintrc, .eslintrc.json)
        if lowered.hasPrefix("."), lowered.contains("rc.") || lowered.hasSuffix("rc") { return symbol("gearshape", .gray) }
        // A name that only starts with a dot (.zshrc) has no extension
        guard let dot = lowered.lastIndex(of: "."), dot != lowered.startIndex else { return plain }
        // What a file is for says more than the language it is written in (a.test.ts, vite.config.js)
        let stem = lowered[..<dot]
        if stem.hasSuffix(".test") || stem.hasSuffix(".spec") || stem.hasSuffix("_test") { return test }
        if stem.hasSuffix(".config") { return symbol("gearshape", .blue) }
        return byExtension[String(lowered[lowered.index(after: dot)...])] ?? plain
    }

    /// Whole names, in lower case
    static let byName: [String: FileIconStyle] = {
        var table: [String: FileIconStyle] = [:]
        func add(_ names: String, _ style: FileIconStyle) {
            for name in names.split(separator: " ") { table[String(name)] = style }
        }
        add(".gitignore .gitattributes .gitmodules .gitkeep .mailmap .git-blame-ignore-revs", git)
        add("agents.md agent.md robots.txt", robot)
        // What is written for one assistant or another: the same sign for all, and nobody's mark
        add("claude.md claude.local.md .claudeignore gemini.md .cursorrules .cursorignore .windsurfrules .aiexclude",
            symbol("sparkles", .purple))
        add("copilot-instructions.md .copilotignore", symbol("sparkles", .purple))
        add("dockerfile containerfile .dockerignore docker-compose.yml docker-compose.yaml compose.yml compose.yaml",
            symbol("shippingbox", .blue))
        add("makefile gnumakefile cmakelists.txt justfile jenkinsfile build.gradle build.gradle.kts", symbol("hammer", .orange))
        add("gemfile rakefile podfile brewfile vagrantfile", symbol("diamond", .red))
        add(".zshrc .bashrc .zprofile .bash_profile .profile .zshenv procfile", symbol("terminal", .green))
        add("package-lock.json package.resolved yarn.lock pnpm-lock.yaml bun.lockb cargo.lock go.sum composer.lock",
            symbol("lock", .gray))
        add("gemfile.lock podfile.lock poetry.lock uv.lock pipfile.lock flake.lock", symbol("lock", .gray))
        add("tsconfig.json jsconfig.json", symbol("gearshape", .blue))
        add(".editorconfig .prettierignore .eslintignore .nvmrc .node-version .python-version .ruby-version",
            symbol("gearshape", .gray))
        add(".tool-versions .swift-version .swiftformat .swiftlint.yml .clang-format .clang-tidy .browserslistrc",
            symbol("gearshape", .gray))
        add("cargo.toml", symbol("gearshape", .brown))
        add("go.mod go.work", symbol("gearshape", .teal))
        add("pyproject.toml requirements.txt pipfile setup.py setup.cfg", symbol("gearshape", .blue))
        add("changelog.md changelog history.md", symbol("clock", .teal))
        add("contributing.md code_of_conduct.md authors contributors codeowners maintainers", symbol("person.2", .green))
        add("security.md", symbol("shield", .red))
        add("todo.md todo todo.txt", symbol("checklist", .green))
        add("notice notice.md", symbol("info.circle", .gray))
        add(".gitlab-ci.yml .travis.yml azure-pipelines.yml bitbucket-pipelines.yml", symbol("arrow.triangle.2.circlepath", .orange))
        add("vercel.json netlify.toml firebase.json fly.toml wrangler.toml", symbol("cloud", .blue))
        return table
    }()

    static let byExtension: [String: FileIconStyle] = {
        var table: [String: FileIconStyle] = [:]
        func add(_ extensions: String, _ style: FileIconStyle) {
            for name in extensions.split(separator: " ") { table[String(name)] = style }
        }
        // Languages
        add("swift swiftinterface playground", symbol("swift", .orange))
        add("js mjs cjs", FileIconStyle(glyph: .letters("JS"), tint: .yellow))
        add("ts mts cts", FileIconStyle(glyph: .letters("TS"), tint: .blue))
        add("jsx tsx", symbol("atom", .teal))
        add("py pyi pyw", code(.blue))
        add("c h", code(.blue))
        add("cpp cc cxx hpp hh hxx", code(.indigo))
        add("m mm", code(.indigo))
        add("go", code(.teal))
        add("rs", code(.brown))
        add("java", code(.red))
        add("kt kts", code(.purple))
        add("rb rake gemspec", symbol("diamond", .red))
        add("php", code(.indigo))
        add("cs", code(.green))
        add("dart", code(.teal))
        add("lua", code(.indigo))
        add("ex exs hs lhs lisp el scm rkt f90 f95", code(.purple))
        add("erl hrl scala sc", code(.red))
        add("ml mli zig", code(.orange))
        add("clj cljs cljc edn", code(.green))
        add("pl pm nix pas r", code(.blue))
        add("nim", code(.yellow))
        add("groovy elm", code(.teal))
        add("sol gd", code(.gray))
        add("svelte", code(.orange))
        add("astro", code(.purple))
        add("proto", code(.green))
        add("graphql gql", code(.pink))
        add("tf tfvars hcl", code(.purple))
        // Markup, styles and templates
        add("html htm xhtml", code(.orange))
        add("ejs hbs mustache pug jade twig liquid erb haml njk jinja j2", code(.orange))
        add("xml plist xsd xsl xslt dtd", code(.green))
        add("vue", code(.green))
        add("css less", symbol("number", .blue))
        add("scss sass styl", symbol("number", .pink))
        // Data and settings
        add("json jsonc json5 jsonl ndjson", symbol("curlybraces", .yellow))
        add("yml yaml", symbol("list.bullet.indent", .purple))
        add("toml ini conf cfg properties xcconfig htaccess", symbol("gearshape", .gray))
        add("lock", symbol("lock", .gray))
        add("sql", symbol("cylinder", .pink))
        add("db sqlite sqlite3 mdb", symbol("cylinder", .blue))
        add("csv tsv xlsx xls numbers ods parquet arrow avro", symbol("tablecells", .green))
        add("ipynb", symbol("chart.bar", .orange))
        add("pem crt cer p12 pfx pub asc gpg sig", symbol("key", .yellow))
        add("entitlements", symbol("shield", .gray))
        // Scripts and building
        add("sh bash zsh fish awk sed vim", symbol("terminal", .green))
        add("bat cmd ps1 psm1", symbol("terminal", .blue))
        add("mk cmake gradle", symbol("hammer", .orange))
        add("csproj sln vcxproj xcodeproj xcworkspace", symbol("hammer", .purple))
        add("dockerfile", symbol("shippingbox", .blue))
        add("diff patch", symbol("plus.forwardslash.minus", .orange))
        // Text
        add("md markdown mdx", symbol("doc.text", .blue))
        add("rst adoc asciidoc org tex bib typ", symbol("doc.text", .indigo))
        add("txt log", symbol("doc.text", .gray))
        add("docx doc rtf pages odt", symbol("doc.richtext", .blue))
        add("pdf", symbol("doc.richtext", .red))
        add("pptx ppt odp", symbol("rectangle.on.rectangle", .orange))
        add("epub mobi azw", symbol("book", .brown))
        add("strings xcstrings po pot", symbol("textformat", .gray))
        // Images, sound, film, type, models
        add("png jpg jpeg gif webp heic ico bmp tiff avif raw cr2 nef", symbol("photo", .purple))
        add("svg", symbol("square.on.circle", .orange))
        add("psd ai sketch fig xd eps indd", symbol("paintpalette", .pink))
        add("mp3 wav m4a aac flac ogg opus mid midi aiff", symbol("waveform", .pink))
        add("mp4 mov m4v webm mkv avi wmv flv", symbol("film", .pink))
        add("srt vtt", symbol("captions.bubble", .gray))
        add("ttf otf woff woff2 eot", symbol("textformat", .red))
        add("usdz usd usda usdc obj stl ply abc blend fbx dae gltf glb 3ds", symbol("cube", .indigo))
        add("glsl hlsl metal frag vert wgsl shader", symbol("cube.transparent", .teal))
        add("storyboard xib", symbol("macwindow", .blue))
        // What is built, packed or installed
        add("zip tar gz tgz bz2 xz 7z rar", symbol("archivebox", .brown))
        add("jar war ear class", symbol("cup.and.saucer", .red))
        add("apk ipa aab", symbol("shippingbox", .green))
        add("exe dll so dylib a o bin out lib wasm", symbol("gearshape.2", .gray))
        add("dmg iso img pkg deb rpm msi", symbol("externaldrive", .gray))
        add("asm s v sv vhd vhdl ino", symbol("memorychip", .teal))
        // Other
        add("ics", symbol("calendar", .red))
        add("eml msg", symbol("envelope", .blue))
        add("url webloc", symbol("link", .blue))
        add("http rest", symbol("globe", .blue))
        add("map", symbol("map", .gray))
        return table
    }()
}

extension EnvironmentValues {
    /// The user's own icons. Without them the app's own show.
    @Entry var icons: IconLibrary?
}

/// The bitmap of an icon: an image of the user's, or one of the app's own icons
struct IconImage: View {
    let image: CGImage
    var scale = IconBitmap.scale

    var body: some View {
        Image(decorative: image, scale: scale)
            .resizable()
            .interpolation(.high)
            .frame(width: IconBitmap.points, height: IconBitmap.points)
    }
}

/// The icon of a file: the image the user chose for its name, or else the app's own
struct FileIcon: View {
    let name: String
    @Environment(\.icons) private var icons
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        switch icons?.file(name, light: colorScheme == .light) ?? .own {
        case .image(let image): IconImage(image: image)
        case .pending: Color.clear.frame(width: 16, height: 16)
        case .own: BuiltInIconView(icon: .file(name))
        }
    }
}
