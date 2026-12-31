import SwiftUI
import TamuCore

/// The color family of a file's icon. The colors themselves are in `Theme`.
enum FileTint: Hashable, Sendable {
    case gray, red, orange, yellow, green, teal, blue, indigo, purple, pink, brown
    /// The color of the Git logo
    case git
    /// The color of the language, tool or product the file is for
    case brand(Brand)
}

/// What the icon of a file looks like: the logo of its language or tool, a system symbol, a badge of up to three
/// letters or one of the app's own marks, in a color family.
/// Chosen from the file's name alone: a few comparisons and dictionary lookups per row of the file tree. Only for the
/// configuration of a web server the folders it is in count as well.
/// The tables are made the first time an icon is asked for.
struct FileIconStyle: Equatable, Sendable {
    enum Glyph: Hashable, Sendable {
        case symbol(String)
        /// Letters on a filled square (NX, TF)
        case letters(String)
        case logo(Logo, dark: Bool = false)
        /// The Git logo, for the files git reads
        case gitLogo
        /// A robot's head, for the instructions written for coding agents
        case robot
    }

    let glyph: Glyph
    /// A logo has its own colors. There it is the one of what goes with the language: its tests, its settings.
    let tint: FileTint

    static let plain = FileIconStyle(glyph: .symbol("doc"), tint: .gray)
    private static let git = FileIconStyle(glyph: .gitLogo, tint: .git)
    // Not blue or violet: a face with two eyes in those colors would bring a chat app's mark to mind
    private static let robot = FileIconStyle(glyph: .robot, tint: .teal)

    private static func symbol(_ name: String, _ tint: FileTint) -> FileIconStyle {
        FileIconStyle(glyph: .symbol(name), tint: tint)
    }

    private static func symbol(_ name: String, _ brand: Brand) -> FileIconStyle { symbol(name, .brand(brand)) }

    private static func code(_ tint: FileTint) -> FileIconStyle {
        symbol("chevron.left.forwardslash.chevron.right", tint)
    }

    private static func code(_ brand: Brand) -> FileIconStyle { code(.brand(brand)) }

    private static func letters(_ letters: String, _ tint: FileTint) -> FileIconStyle {
        FileIconStyle(glyph: .letters(letters), tint: tint)
    }

    private static func letters(_ letters: String, _ brand: Brand) -> FileIconStyle { self.letters(letters, .brand(brand)) }

    private static func logo(_ logo: Logo, _ tint: FileTint = .gray) -> FileIconStyle {
        FileIconStyle(glyph: .logo(logo), tint: tint)
    }

    private static func logo(_ logo: Logo, _ brand: Brand) -> FileIconStyle { self.logo(logo, .brand(brand)) }

    private static func settings(_ brand: Brand) -> FileIconStyle { symbol("gearshape", brand) }

    /// The style for a file name: by the whole name first (whatever its case), then by what the name starts
    /// with or says about the file's purpose, then by extension. `path` is where the file is, when that is known.
    static func of(_ name: String, path: String? = nil) -> FileIconStyle {
        let lowered = name.lowercased()
        if let style = byName[lowered] { return style }
        // What stands before the pattern's own ending (nginx.conf.template, phpunit.xml.dist)
        if let original = Language.withoutCopySuffix(name) { return of(original, path: path.map { String($0.dropLast(name.count - original.count)) }) }
        if isPaper(lowered, "readme") { return symbol("info.circle", .blue) }
        if isPaper(lowered, "license") || isPaper(lowered, "licence") { return symbol("checkmark.seal", .yellow) }
        if lowered.hasPrefix(".env") { return symbol("gearshape", .yellow) }
        if let original = Language.original(ofVariant: name) { return of(original) }
        if isComposition(lowered) { return symbol("shippingbox", .docker) }
        switch WebServer.of(path ?? name) {
        case .nginx: return letters("NX", .nginx)
        case .apache: return letters("AP", .apache)
        case nil: break
        }
        // The settings of a tool, with or without an extension (.eslintrc, .eslintrc.json)
        if lowered.hasPrefix("."), let end = lowered.range(of: "rc", options: .backwards),
           end.upperBound == lowered.endIndex || lowered[end.upperBound] == "." {
            return byTool[String(lowered[lowered.index(after: lowered.startIndex)..<end.lowerBound])] ?? symbol("gearshape", .gray)
        }
        // A name that only starts with a dot (.zshrc) has no extension
        guard let dot = lowered.lastIndex(of: "."), dot != lowered.startIndex else { return plain }
        // What a file is for says more than the language it is written in (a.test.ts, vite.config.js)
        let stem = lowered[..<dot]
        let ending = String(lowered[lowered.index(after: dot)...])
        if stem.hasSuffix(".stories") || stem.hasSuffix(".story") { return logo(.storybook) }
        if stem.hasSuffix(".cy") { return logo(.cypress, .cypress) }
        for part in [".config", ".conf", ".setup", ".workspace", "-setup", "-preset"] where stem.hasSuffix(part) {
            if let style = byTool[String(stem.dropLast(part.count))] { return style }
        }
        if isTest(stem: stem, name: name.dropLast(ending.count + 1), ending) {
            return symbol("flask", byExtension[ending]?.tint ?? .teal)
        }
        if stem.hasSuffix(".config") { return symbol("gearshape", .blue) }
        if stem.hasPrefix("tsconfig") || stem.hasPrefix("jsconfig"), ending == "json" { return settings(.typescript) }
        if ending == "ts", stem.hasSuffix(".component") || stem.hasSuffix(".directive") { return logo(.angular) }
        if ending == "php", stem.hasSuffix(".blade") { return letters("BL", .laravel) }
        return byExtension[ending] ?? plain
    }

    /// README, README.ja.md, LICENSE-MIT: the word itself, and what follows is no code (`license.go`, `license.css`)
    private static func isPaper(_ lowered: String, _ word: String) -> Bool {
        guard lowered.hasPrefix(word), let next = lowered.dropFirst(word.count).first else { return lowered == word }
        guard !next.isLetter else { return false }
        let language = Language.detect(URL(filePath: "/" + lowered, directoryHint: .notDirectory))
        return language.isProse || language.name == "HTML"
    }

    /// docker-compose.yml, compose.override.yaml
    private static func isComposition(_ lowered: String) -> Bool {
        (lowered.hasPrefix("docker-compose.") || lowered.hasPrefix("compose.")) && (lowered.hasSuffix(".yml") || lowered.hasSuffix(".yaml"))
    }

    // MARK: - Tests

    /// The languages whose test tools go by a file's name
    private static let testable = Set("""
        js mjs cjs jsx ts mts cts tsx vue svelte coffee py php rb java kt kts scala groovy swift m mm cs fs vb go rs dart \
        ex exs erl lua c cc cpp cxx h hpp hs elm ml clj cljs cljc jl r zig nim cr pl t sh bats sol gd
        """.split(separator: " ").map(String.init))

    /// Whether the name is one by which a test tool finds its tests: `a.test.ts` and `a.spec.js` (Jest, Vitest,
    /// Playwright, Jasmine), `test_a.py` and `a_test.py` (pytest), `a_test.go`, `a_spec.rb` (RSpec), `ATest.php`
    /// (PHPUnit, Pest), `ATests.swift` (XCTest), `ATest.java` (JUnit), `ASpec.scala`, `a-test.js` (Ember, Mocha).
    /// `stem` is the name without its extension and in lower case, `name` in the case it is written in: `Latest.php`
    /// is no test.
    private static func isTest(stem: Substring, name: Substring, _ ending: String) -> Bool {
        guard testable.contains(ending) else { return false }
        // Go has this one rule and no other, and goes by the case
        if ending == "go" { return name.hasSuffix("_test") }
        if stem.hasSuffix("_test") { return true }
        if stem.hasSuffix(".test") || stem.hasSuffix(".spec") { return true }
        if ["test", "tests", "spec", "conftest", "setuptests", "testcase"].contains(stem) { return true }
        for part in ["_spec", "_tests", "_unittest", "-test", "-spec", ".tests", ".e2e", ".e2e-spec", ".test-d"] where stem.hasSuffix(part) { return true }
        if stem.hasPrefix("test_") || ["spec_helper", "rails_helper", "test_helper"].contains(stem) { return true }
        return ["Test", "Tests", "Spec", "Specs", "TestCase", "Cest"].contains { name.hasSuffix($0) }
    }

    // MARK: - The tables

    /// Whole names, in lower case
    static let byName: [String: FileIconStyle] = {
        var table: [String: FileIconStyle] = [:]
        func add(_ names: String, _ style: FileIconStyle) {
            for name in names.split(separator: " ") { table[String(name)] = style }
        }
        add(".gitignore .gitattributes .gitmodules .gitkeep .mailmap .git-blame-ignore-revs .gitconfig", git)
        add("agents.md agent.md robots.txt", robot)
        // What is written for one assistant or another: the same sign for all, nobody's mark, in the color of the one
        // it is for. Where that is black it is the neutral purple.
        add("claude.md claude.local.md .claudeignore .mcp.json", symbol("sparkles", .claude))
        add("gemini.md .geminiignore .aiexclude", symbol("sparkles", .gemini))
        add(".cursorrules .cursorignore .windsurfrules copilot-instructions.md .copilotignore", symbol("sparkles", .purple))
        add("dockerfile containerfile .dockerignore", symbol("shippingbox", .docker))
        add("makefile gnumakefile justfile", symbol("hammer", .orange))
        add("cmakelists.txt cmakepresets.json", symbol("hammer", .cmake))
        add("build.gradle settings.gradle build.gradle.kts settings.gradle.kts gradle.properties gradlew", symbol("hammer", .teal))
        add("pom.xml mvnw build.xml", symbol("hammer", .java))
        add("build workspace build.bazel workspace.bazel module.bazel .bazelrc", symbol("hammer", .bazel))
        add("jenkinsfile", symbol("arrow.triangle.2.circlepath", .jenkins))
        add("vagrantfile", symbol("shippingbox", .vagrant))
        add("brewfile", symbol("diamond", .homebrew))
        add("podfile", symbol("diamond", .cocoapods))
        add("gemfile rakefile guardfile fastfile appfile .ruby-version .irbrc", logo(.ruby, .ruby))
        add("config.ru routes.rb", letters("RR", .rails))
        add(".rspec", symbol("flask", .ruby))
        add(".zshrc .bashrc .zprofile .bash_profile .profile .zshenv .bash_aliases .envrc", logo(.bash, .bash))
        add("procfile", symbol("terminal", .green))
        // Packages: what is installed, and in which versions
        add("package.json .node-version .nvmrc", logo(.node, .node))
        add(".npmrc .npmignore", symbol("gearshape", .npm))
        add("package-lock.json npm-shrinkwrap.json", symbol("lock", .npm))
        add("yarn.lock", symbol("lock", .yarn))
        add(".yarnrc .yarnrc.yml", logo(.yarn, .yarn))
        add("pnpm-lock.yaml", symbol("lock", .pnpm))
        add("pnpm-workspace.yaml .pnpmfile.cjs", logo(.pnpm, .pnpm))
        add("bun.lock bun.lockb bunfig.toml", logo(.bun))
        add("deno.json deno.jsonc deno.lock", logo(.deno))
        add("composer.json", symbol("curlybraces", .composer))
        add("composer.lock", symbol("lock", .composer))
        add("cargo.lock package.resolved flake.lock", symbol("lock", .gray))
        add("go.sum", symbol("lock", .go))
        add("gemfile.lock", symbol("lock", .ruby))
        add("podfile.lock", symbol("lock", .cocoapods))
        add("poetry.lock pipfile.lock", symbol("lock", .python))
        add("uv.lock", symbol("lock", .uv))
        add("pubspec.lock", symbol("lock", .dart))
        add("mix.lock", symbol("lock", .elixir))
        add("cargo.toml rustfmt.toml clippy.toml rust-toolchain.toml rust-toolchain", symbol("gearshape", .brown))
        add("go.mod go.work", symbol("gearshape", .go))
        add("pyproject.toml requirements.txt requirements-dev.txt pipfile setup.py setup.cfg .python-version", symbol("gearshape", .python))
        add("pubspec.yaml analysis_options.yaml", symbol("gearshape", .dart))
        add("mix.exs", symbol("gearshape", .elixir))
        add("php.ini php-fpm.conf .php-cs-fixer.php .php-cs-fixer.dist.php phpstan.neon phpstan.neon.dist psalm.xml rector.php pint.json",
            symbol("gearshape", .php))
        // Frameworks
        add("artisan", letters("LA", .laravel))
        add("symfony.lock", symbol("lock", .gray))
        add("manage.py", letters("DJ", .django))
        add("wp-config.php wp-config-sample.php wp-load.php", letters("WP", .wordpress))
        add("angular.json .angular-cli.json", logo(.angular))
        add("nest-cli.json", symbol("gearshape", .nest))
        add("vue.config.js", symbol("gearshape", .vue))
        add("project.godot export_presets.cfg", logo(.godot))
        // Tests and what checks the code
        add("phpunit.xml pest.php behat.yml codeception.yml", symbol("flask", .php))
        add("pytest.ini conftest.py tox.ini noxfile.py", logo(.pytest, .pytest))
        add(".eslintignore", logo(.eslint))
        add(".prettierignore", logo(.prettier))
        add("cucumber.yml", symbol("flask", .cucumber))
        add("tsconfig.json jsconfig.json tslint.json", symbol("gearshape", .typescript))
        add(".editorconfig .tool-versions .browserslistrc .clang-format .clang-tidy", symbol("gearshape", .gray))
        add(".swift-version .swiftformat .swiftlint.yml", symbol("gearshape", .swift))
        add("renovate.json .renovaterc renovate.json5", symbol("arrow.triangle.2.circlepath", .renovate))
        add("dependabot.yml dependabot.yaml", symbol("arrow.triangle.2.circlepath", .blue))
        // Papers
        add("changelog.md changelog history.md", symbol("clock", .teal))
        add("contributing.md code_of_conduct.md authors contributors codeowners maintainers", symbol("person.2", .green))
        add("security.md", symbol("shield", .red))
        add("todo.md todo todo.txt", symbol("checklist", .green))
        add("notice notice.md", symbol("info.circle", .gray))
        // Servers, and where things run
        add("caddyfile", letters("CA", .caddy))
        add("haproxy.cfg", letters("HA", .haproxy))
        add("traefik.yml traefik.yaml traefik.toml", letters("TR", .traefik))
        add("my.cnf mysqld.cnf", symbol("cylinder", .mysql))
        add("postgresql.conf pg_hba.conf", symbol("cylinder", .postgres))
        add("redis.conf sentinel.conf", symbol("cylinder", .redis))
        add("supervisord.conf ssh_config sshd_config crontab", symbol("server.rack", .gray))
        add("ansible.cfg", symbol("server.rack", .ansible))
        add("chart.yaml kustomization.yaml kustomization.yml skaffold.yaml", symbol("shippingbox", .kubernetes))
        add(".gitlab-ci.yml", symbol("arrow.triangle.2.circlepath", .gitlab))
        add(".travis.yml", symbol("arrow.triangle.2.circlepath", .travis))
        add("azure-pipelines.yml", symbol("arrow.triangle.2.circlepath", .azure))
        add("bitbucket-pipelines.yml", symbol("arrow.triangle.2.circlepath", .bitbucket))
        add("vercel.json fly.toml", symbol("cloud", .gray))
        add("netlify.toml", symbol("cloud", .netlify))
        add("firebase.json .firebaserc firestore.rules", symbol("cloud", .firebase))
        add("wrangler.toml wrangler.json wrangler.jsonc", symbol("cloud", .cloudflare))
        add("serverless.yml serverless.yaml", symbol("cloud", .serverless))
        return table
    }()

    /// Tools whose settings are in files called after them (`vite.config.ts`, `.eslintrc.json`, `jest.setup.js`)
    static let byTool: [String: FileIconStyle] = [
        "vite": logo(.vite), "electron.vite": logo(.vite), "vitest": logo(.vitest), "jest": logo(.jest, .jest),
        "playwright": symbol("flask", .playwright), "playwright-ct": symbol("flask", .playwright), "cypress": logo(.cypress, .cypress),
        "karma": symbol("flask", .teal), "mocha": symbol("flask", .mocha), "wdio": symbol("flask", .orange),
        "eslint": logo(.eslint), "prettier": logo(.prettier), "babel": symbol("gearshape", .babel), "webpack": logo(.webpack),
        "webpack.common": logo(.webpack), "webpack.dev": logo(.webpack), "webpack.prod": logo(.webpack), "rollup": logo(.rollup),
        "postcss": symbol("gearshape", .postcss), "tailwind": symbol("gearshape", .tailwind), "svelte": logo(.svelte, .svelte),
        "nuxt": logo(.nuxt), "astro": symbol("gearshape", .astro), "vue": symbol("gearshape", .vue), "next": symbol("gearshape", .gray),
        "prisma": logo(.prisma), "electron-builder": symbol("gearshape", .electron), "react-router": symbol("gearshape", .react),
        "swagger": symbol("gearshape", .green), "bash": logo(.bash, .bash), "zsh": logo(.bash, .bash), "npm": symbol("gearshape", .npm),
        "yarn": logo(.yarn, .yarn), "pylint": symbol("gearshape", .python), "coverage": symbol("flask", .python), "vim": symbol("terminal", .vim),
    ]

    static let byExtension: [String: FileIconStyle] = {
        var table: [String: FileIconStyle] = [:]
        func add(_ extensions: String, _ style: FileIconStyle) {
            for name in extensions.split(separator: " ") { table[String(name)] = style }
        }
        // Languages
        add("swift swiftinterface playground", symbol("swift", .swift))
        add("js mjs cjs", logo(.javascript, .javascript))
        add("ts mts cts", letters("TS", .typescript))
        // React: an atom, which is no mark of anybody's. In the color of React, and with types in that of TypeScript.
        add("jsx", symbol("atom", .react))
        add("tsx", symbol("atom", .typescript))
        add("py pyi pyw", logo(.python, .python))
        add("c", letters("C", .c))
        add("h", letters("H", .c))
        add("cpp cc cxx ipp tpp cu", logo(.cpp, .cpp))
        add("hpp hh hxx", letters("H", .cpp))
        add("m", letters("M", .blue))
        add("mm", letters("MM", .blue))
        add("go", logo(.go, .go))
        add("rs", logo(.rust, .brown))
        add("java jsp jspf", symbol("cup.and.saucer", .java))
        add("kt kts", logo(.kotlin, .kotlin))
        add("rb rake gemspec ru jbuilder", logo(.ruby, .ruby))
        add("php phtml php3 php4 php5 php7 php8 phps inc", logo(.php, .php))
        add("cs csx", letters("C#", .csharp))
        add("fs fsi fsx", logo(.fsharp, .fsharp))
        add("vb bas vbs", letters("VB", .visualBasic))
        add("cshtml razor vbhtml", code(.csharp))
        add("csproj fsproj vbproj sln slnx nupkg nuspec", logo(.dotnet, .csharp))
        add("dart", letters("D", .dart))
        add("lua luau rockspec", logo(.lua, .indigo))
        add("ex exs eex heex leex", logo(.elixir, .elixir))
        add("erl hrl", logo(.erlang, .erlang))
        add("gleam", logo(.gleam, .gleam))
        add("hs lhs hsc cabal", logo(.haskell, .haskell))
        add("purs", letters("PS", .gray))
        add("elm", logo(.elm, .elm))
        add("ml mli mll mly", logo(.ocaml, .ocaml))
        add("re rei res resi", letters("RE", .red))
        add("scala sc sbt", logo(.scala, .scala))
        add("groovy gvy", letters("GR", .groovy))
        add("clj cljs cljc edn", logo(.clojure, .clojure))
        add("lisp lsp cl el scm ss asd", letters("λ", .gray))
        add("rkt", letters("λ", .racket))
        add("zig zon", logo(.zig, .zig))
        add("nim nims nimble", logo(.nim, .nim))
        add("cr", letters("CR", .gray))
        add("d di", letters("D", .red))
        add("pl pm t psgi", logo(.perl, .perl))
        add("raku rakumod p6 pm6", letters("RK", .purple))
        add("r rmd rdata rds", logo(.r, .r))
        add("jl", letters("JL", .julia))
        add("matlab octave mat", letters("MAT", .orange))
        add("f for f77 f90 f95 f03 f08", logo(.fortran, .fortran))
        add("pas pp dpr dfm lpr", letters("PAS", .red))
        add("ada adb ads", letters("ADA", .blue))
        add("cob cbl cpy", letters("COB", .blue))
        add("sol", logo(.solidity))
        add("hx", letters("HX", .orange))
        add("coffee litcoffee", symbol("cup.and.saucer", .brown))
        add("gd tscn tres", logo(.godot))
        add("tcl tk", letters("TCL", .yellow))
        add("nix", logo(.nix))
        add("scad", symbol("cube", .yellow))
        // Files that describe something for a program
        add("proto thrift", code(.green))
        add("graphql gql graphqls", symbol("point.3.connected.trianglepath.dotted", .graphql))
        add("prisma", logo(.prisma))
        add("tf tfvars hcl tofu tfstate", letters("TF", .terraform))
        add("bicep bicepparam", letters("BI", .azure))
        add("cue jsonnet libsonnet", code(.gray))
        // Markup, styles and templates
        add("html htm xhtml shtml", logo(.html5, .html))
        add("ejs eta", code(.javascript))
        add("hbs handlebars mustache", code(.handlebars))
        add("pug jade", logo(.pug))
        add("twig", code(.twig))
        add("liquid njk jinja jinja2 j2", code(.red))
        add("erb rhtml haml slim", code(.rails))
        add("xml xsd xsl xslt dtd plist", code(.xml))
        add("vue", letters("V", .vue))
        add("svelte", logo(.svelte, .svelte))
        add("astro", letters("AS", .astro))
        add("css pcss postcss", logo(.css, .css))
        add("scss sass", letters("S", .sass))
        add("less", letters("L", .indigo))
        add("styl stylus", letters("ST", .gray))
        // Data and settings
        add("json jsonc json5 jsonl ndjson geojson webmanifest", symbol("curlybraces", .yellow))
        add("yml yaml", symbol("list.bullet.indent", .yaml))
        add("toml", logo(.toml, .toml))
        add("ini conf cfg cnf properties xcconfig env service socket timer desktop reg", symbol("gearshape", .gray))
        add("nginx nginxconf", letters("NX", .nginx))
        add("htaccess htpasswd", letters("AP", .apache))
        add("lock", symbol("lock", .gray))
        add("sql psql ddl dml", symbol("cylinder", .pink))
        add("db sqlite sqlite3 mdb", symbol("cylinder", .blue))
        add("csv tsv ods numbers parquet arrow avro", symbol("tablecells", .green))
        add("xlsx xls xlsm", symbol("tablecells", .excel))
        add("ipynb", logo(.jupyter, .jupyter))
        add("pem key crt cer p12 pfx pub asc gpg sig", symbol("key", .yellow))
        add("entitlements", symbol("shield", .gray))
        // Scripts and building
        add("sh bash zsh ksh bats command", logo(.bash, .bash))
        add("fish awk sed", symbol("terminal", .green))
        add("vim", symbol("terminal", .vim))
        add("bat cmd", symbol("terminal", .gray))
        add("ps1 psm1 psd1", symbol("terminal", .powershell))
        add("applescript scpt", symbol("terminal", .gray))
        add("mk mak just", symbol("hammer", .orange))
        add("cmake", symbol("hammer", .cmake))
        add("gradle", symbol("hammer", .teal))
        add("bzl bazel star", symbol("hammer", .bazel))
        add("vcxproj xcodeproj xcworkspace", symbol("hammer", .blue))
        add("dockerfile containerfile", symbol("shippingbox", .docker))
        add("diff patch", symbol("plus.forwardslash.minus", .git))
        add("feature", symbol("flask", .cucumber))
        add("snap", symbol("flask", .jest))
        add("xctestplan", symbol("flask", .swift))
        // Text
        add("md markdown mdx mdc", logo(.markdown))
        add("tex sty cls bib ltx dtx", letters("TEX", .latex))
        add("typ", symbol("doc.text", .typst))
        add("rst adoc asciidoc org", symbol("doc.text", .indigo))
        add("txt log", symbol("doc.text", .gray))
        add("docx doc", symbol("doc.richtext", .word))
        add("rtf pages odt", symbol("doc.richtext", .blue))
        add("pdf", symbol("doc.richtext", .red))
        add("pptx ppt", symbol("rectangle.on.rectangle", .powerpoint))
        add("odp", symbol("rectangle.on.rectangle", .orange))
        add("epub mobi azw", symbol("book", .brown))
        add("strings xcstrings stringsdict po pot arb", symbol("textformat", .gray))
        // Images, sound, film, type, models
        add("png jpg jpeg gif webp heic ico icns bmp tiff avif raw cr2 nef", symbol("photo", .purple))
        add("svg", logo(.svg, .svg))
        add("psd ai xd eps indd sketch", symbol("paintpalette", .pink))
        add("fig", symbol("paintpalette", .figma))
        add("mp3 wav m4a aac flac ogg opus mid midi aiff", symbol("waveform", .pink))
        add("mp4 mov m4v webm mkv avi wmv flv", symbol("film", .pink))
        add("srt vtt", symbol("captions.bubble", .gray))
        add("ttf otf woff woff2 eot", symbol("textformat", .red))
        add("usdz usd usda usdc obj stl ply abc fbx dae gltf glb 3ds", symbol("cube", .indigo))
        add("blend", symbol("cube", .blender))
        add("glsl hlsl metal frag vert geom comp wgsl shader", symbol("cube.transparent", .teal))
        add("storyboard xib", symbol("macwindow", .blue))
        // What is built, packed or installed
        add("zip tar gz tgz bz2 xz 7z rar zst", symbol("archivebox", .brown))
        add("jar war ear class", symbol("archivebox", .java))
        add("apk ipa aab", symbol("shippingbox", .green))
        add("exe dll so dylib a o bin out lib", symbol("gearshape.2", .gray))
        add("wasm wat wast", logo(.wasm, .wasm))
        add("dmg iso img pkg deb rpm msi", symbol("externaldrive", .gray))
        add("asm s nasm ll v vh sv svh vhd vhdl ino", symbol("memorychip", .teal))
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
    /// Where the file is, when it is a file and not only a name
    var path: String?
    @Environment(\.icons) private var icons
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        switch icons?.file(name, light: colorScheme == .light) ?? .own {
        case .image(let image): IconImage(image: image)
        case .pending: Color.clear.frame(width: 16, height: 16)
        case .own: BuiltInIconView(icon: .file(name, path: path))
        }
    }
}
