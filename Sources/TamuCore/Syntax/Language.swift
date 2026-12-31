import Foundation

/// A language definition. The lexer (`Lexer`) works from this table alone.
/// To support a new language, add one entry to `Language.all`. The lists are written as text, words with a space between
/// them and characters without one, and are taken apart where they are used: as sets the table took 60 KB more.
package struct Language: Sendable {
    package let name: String
    /// What a file's name ends with after a dot. One can have a dot in it (`blade.php`): the longest that fits counts.
    package let extensions: String
    package var fileNames = ""
    package var keywords = ""
    /// Built-in types, constants and the like (including true/false/nil)
    package var builtins = ""
    package var lineComments: [String] = []
    package var blockComment: (open: String, close: String)? = nil
    /// Comments with other marks, besides `blockComment`. One whose mark begins with `=` (Ruby's `=begin`) has whole lines:
    /// both marks count only at the start of a line.
    package var moreBlockComments: [(open: String, close: String)] = []
    /// A line comment has to be the first thing of its line (INI, batch files)
    package var commentsStartLines = false
    /// Lines are made a comment with `blockComment`, though `lineComments` are read as well
    package var prefersBlockComment = false
    package var stringDelimiters = "\"'"
    /// Multi-line strings in """ / '''
    package var tripleQuotes = false
    /// The delimiters whose strings go on over the end of a line. Those of a backtick always do.
    package var multilineStrings = ""
    /// Strings with marks of their own (Lua's `[[ ]]`), in which nothing else has a meaning
    package var blockStrings: [(open: String, close: String)] = []
    /// What stands before the name of a heredoc
    package var heredocs: [String] = []
    /// A `'` is a quote only around a single character. Elsewhere it belongs to a name or a type (`x'`, `'a`).
    package var charLiterals = false
    /// A backslash takes the meaning from the quote that follows it
    package var backslashEscapes = true
    /// Color identifiers that start with an uppercase letter as types
    package var capitalizedIsType = true
    /// Match keywords case-insensitively (SQL and the like)
    package var caseInsensitive = false
    /// Extra characters allowed in identifiers ($, - and so on)
    package var extraIdentChars = "_"
    /// Characters that can stand at the end of an identifier and nowhere else in it (Ruby's `empty?`)
    package var wordEndings = ""
    /// Sigils that prefix an identifier (Swift's @attribute, C's #include, …). The sigil and the word together count as a keyword
    package var prefixSigils = ""
    /// Sigils of variables (PHP's `$name`), which are never keywords, whatever they are called. Among the built-in names
    /// one is listed with its sigil (`$this`).
    package var variableSigils = ""
    package var colorsVariables = false
    package var heads = Heads.none
    /// The language has tags in it, and other languages between them
    package var markup: Markup? = nil
    /// A slash where a value can stand begins a regular expression (JavaScript, TypeScript)
    package var hasRegexLiterals = false
    /// Tags can stand where a value can (JSX)
    package var readsJSX = false

    /// What is misread in a string does not go on in the lines behind it. Compared with the language's own parser for
    /// JavaScript, TypeScript, PHP, Python and Ruby (whose quotes are read to the end of the line only, for that reason:
    /// `?"`, `/"/`). Others have quotes that are misread now and then (Go's `\`, Elixir's ?").
    var hasExactStrings: Bool { markup != nil || hasRegexLiterals || ["Python", "Ruby"].contains(name) }

    /// A block comment can stand in another one
    var nestsComments: Bool {
        ["Swift", "Kotlin", "Rust", "Scala", "Dart", "OCaml", "F#", "Haskell", "Elm", "Julia", "Nim", "Lisp", "Scheme"].contains(name)
    }

    /// Text to be read more than code: its long lines are wrapped
    package var isProse: Bool { ["Markdown", "LaTeX", "Typst", Self.plainText.name].contains(name) }

    /// The words that are keywords for where they stand, whatever they are
    package enum Heads: Sendable {
        case none
        /// The first word of each line (Apache's directives)
        case line
        /// The first word after a `;`, `{` or `}` (nginx's directives)
        case statement
        /// What stands before a `=` or `:` at the start of a line, and `[section]` lines (INI)
        case key
    }

    /// How a language with tags (HTML and what is built on it) is read
    package struct Markup: Sendable {
        /// Code of another language between two marks
        package struct Island: Sendable {
            let open: String
            let close: String
            /// The name of the language. nil: what is between the marks is a comment.
            package let language: String?
            /// It is of the language of a template, and stands anywhere in the page: also in a script, a style and a comment
            var inCode = true
            /// Its end is not looked for in the strings of the code (PHP's `?>`)
            var readsToEnd = false
            /// `open`, which is in lower case here, counts in any (`<?PHP`)
            var ignoresCase = false
        }

        package var islands: [Island] = []
        /// `<script>` and `<style>` have code in them
        var hasScripts = true
        /// `{ }` holds an expression in this language (Svelte, Astro)
        package var braces: String?
        /// The language of the part between two `---` at the start of the file (Astro)
        package var frontMatter: String?
        /// The language of what `@name( )` is given (Blade)
        package var directives: String?
        /// Parts that a template hands on as they are, with what looks like its comments in them (`@verbatim`), or that are
        /// run without a word about them in this table (PHP in a file called HTML)
        var raw: [(open: String, close: String)] = []
        /// The comment of the tags, where `blockComment` is that of the code between them (PHP)
        var comment: (open: String, close: String)? = nil
        /// The islands in such a comment are not run. PHP is: it is done before anybody reads the page. And ERB's own comment
        /// ends with the first `%>`.
        var commentStopsIslands = true
    }

    package static let plainText = Language(name: "Plain Text", extensions: "", stringDelimiters: "", capitalizedIsType: false)

    package static func detect(_ url: URL) -> Language {
        if let server = WebServer.of(url.path) { return named(server.rawValue) }
        let file = withoutCopySuffix(url.lastPathComponent) ?? url.lastPathComponent
        return find(original(ofVariant: file) ?? file) ?? .plainText
    }

    /// The file that one is a variant of (`Dockerfile.php` for PHP, `Makefile.inc`, `.env.staging`). A paper about it
    /// (`Dockerfile.md`) is none, and neither is a script that makes one or stands in for it (`Makefile.PL`, `.env.local.php`).
    package static func original(ofVariant file: String) -> String? {
        let lowered = file.lowercased()
        guard ![".md", ".txt"].contains(where: lowered.hasSuffix) else { return nil }
        guard let name = ["Dockerfile", "Containerfile", "Makefile", "Jenkinsfile", ".env"].first(where: { lowered.hasPrefix($0.lowercased() + ".") }) else { return nil }
        let ending = lowered.split(separator: ".").last.map(String.init) ?? ""
        return ["Makefile", ".env"].contains(name) && ending != "inc" && index.extensions[ending] != nil ? nil : name
    }

    package static func named(_ name: String) -> Language { index.names[name].map { all[$0] } ?? .plainText }

    private static func find(_ file: String) -> Language? {
        if let known = index.files[file] { return all[known] }
        // From the longest: blade.php, then php
        var rest = file.lowercased()[...]
        while let dot = rest.firstIndex(of: ".") {
            rest = rest[rest.index(after: dot)...]
            if let known = index.extensions[String(rest)] { return all[known] }
        }
        return nil
    }

    /// The name of the file that one is a pattern for (`nginx.conf.template`, `phpunit.xml.dist`, `config.php.example`)
    package static func withoutCopySuffix(_ file: String) -> String? {
        var name = file
        while let suffix = [".template", ".tmpl", ".example", ".sample", ".dist", ".j2", ".bak", ".orig"]
            .first(where: { name.count > $0.count && name.lowercased().hasSuffix($0) }) { name.removeLast(suffix.count) }
        return name.count < file.count ? name : nil
    }

    private static let index: (names: [String: Int], files: [String: Int], extensions: [String: Int]) = {
        var names: [String: Int] = [:], files: [String: Int] = [:], extensions: [String: Int] = [:]
        for (place, language) in all.enumerated() {
            names[language.name] = place
            for file in words(language.fileNames) { files[file] = place }
            for name in words(language.extensions) { extensions[name] = place }
        }
        return (names, files, extensions)
    }()

    package static func words(_ text: String) -> [String] { text.utf8.split(separator: UInt8(ascii: " ")).map { String($0)! } }

    package static let all: [Language] = {
        let cKeywords = "auto break case char const continue default do double else enum extern float for goto if inline int long register restrict return short signed sizeof static struct switch typedef union unsigned void volatile while"
        let cppKeywords = cKeywords + " alignas alignof and bool catch class concept constexpr consteval co_await co_return co_yield decltype delete explicit export friend mutable namespace new noexcept not operator or override private protected public requires static_assert template this thread_local throw try typeid typename using virtual final import module"
        let jsKeywords = "async await break case catch class const continue debugger default delete do else export extends finally for from function if import in instanceof let new of return static super switch this throw try typeof var void while with yield get set as"
        let jsBuiltins = "true false null undefined NaN Infinity console window document globalThis"
        let tsKeywords = jsKeywords + " abstract declare enum implements interface keyof namespace private protected public readonly type satisfies is infer"
        let tsBuiltins = "true false null undefined string number boolean any unknown never object symbol bigint console"
        let lispKeywords = "def defn defn- defmacro defmulti defmethod defprotocol defrecord deftype defonce ns fn let letfn loop recur if if-not if-let when when-not when-let when-first cond condp case do doseq dotimes for quote var try catch finally throw new set! import require use defun defvar defconst defcustom defparameter defclass defgeneric defstruct defpackage in-package lambda let* letrec flet labels progn prog1 setq setf cond unless dolist return return-from define define-syntax define-struct define-record-type begin else provide module interactive"
        let php = Markup.Island(open: "<?php", close: "?>", language: "PHP", readsToEnd: true, ignoresCase: true)
        let phpEcho = Markup.Island(open: "<?=", close: "?>", language: "PHP", readsToEnd: true)
        // The short form of the first: `<?xml` is none
        let phpShort = [" ", "\n"].map { Markup.Island(open: "<?" + $0, close: "?>", language: "PHP", readsToEnd: true) }

        func javaScript(_ name: String, _ extensions: String) -> Language {
            Language(name: name, extensions: extensions,
                     keywords: jsKeywords, builtins: jsBuiltins,
                     lineComments: ["//"], blockComment: ("/*", "*/"),
                     stringDelimiters: "\"'`", extraIdentChars: "_$", hasRegexLiterals: true, readsJSX: true)
        }
        func typeScript(_ name: String, _ extensions: String, hasTags: Bool) -> Language {
            Language(name: name, extensions: extensions,
                     keywords: tsKeywords, builtins: tsBuiltins,
                     lineComments: ["//"], blockComment: ("/*", "*/"),
                     stringDelimiters: "\"'`", extraIdentChars: "_$", prefixSigils: "@", hasRegexLiterals: true, readsJSX: hasTags)
        }
        /// `#` for comments and nothing else that is special: the files of many small tools
        func settings(_ name: String, _ extensions: String, _ fileNames: String, comments: [String]) -> Language {
            Language(name: name, extensions: extensions, fileNames: fileNames,
                     builtins: "true false yes no on off none null",
                     lineComments: comments, commentsStartLines: true, stringDelimiters: "\"", capitalizedIsType: false,
                     extraIdentChars: "_-.", heads: .key)
        }
        func shader(_ name: String, _ extensions: String, _ more: String) -> Language {
            Language(name: name, extensions: extensions,
                     keywords: "break case const continue default discard do else enum for if in inout out return static struct switch uniform while " + more,
                     builtins: "true false void bool int uint float double half vec2 vec3 vec4 ivec2 ivec3 ivec4 mat2 mat3 mat4 float2 float3 float4 float2x2 float3x3 float4x4 sampler2D samplerCube texture2d f32 i32 u32",
                     lineComments: ["//"], blockComment: ("/*", "*/"), prefixSigils: "#@")
        }

        return [
            Language(name: "Swift", extensions: "swift swiftinterface", fileNames: "Package.swift",
                     keywords: "actor any associatedtype async await break case catch class continue convenience default defer deinit didSet do dynamic else enum extension fallthrough fileprivate final for func get guard if import in indirect init inout internal is isolated lazy let mutating nonisolated nonmutating open operator optional override package private protocol public repeat required rethrows return self Self set some static struct subscript super switch throw throws try typealias unowned var weak where while willSet consume borrowing consuming",
                     builtins: "true false nil",
                     lineComments: ["//"], blockComment: ("/*", "*/"),
                     stringDelimiters: "\"", tripleQuotes: true, prefixSigils: "@#"),
            Language(name: "Python", extensions: "py pyi pyw", fileNames: "SConstruct SConscript",
                     keywords: "and as assert async await break class continue def del elif else except finally for from global if import in is lambda match case nonlocal not or pass raise return try while with yield",
                     builtins: "True False None self cls int str float bool list dict set tuple bytes object type len range print isinstance super",
                     lineComments: ["#"], tripleQuotes: true, capitalizedIsType: true, prefixSigils: "@"),
            javaScript("JavaScript", "js mjs cjs"),
            javaScript("JSX", "jsx"),
            typeScript("TypeScript", "ts mts cts", hasTags: false),
            typeScript("TSX", "tsx", hasTags: true),
            Language(name: "JSON", extensions: "json jsonc json5 jsonl ndjson webmanifest geojson",
                     fileNames: ".prettierrc .eslintrc .babelrc .swcrc .stylelintrc composer.lock Pipfile.lock Package.resolved",
                     builtins: "true false null",
                     lineComments: ["//"], blockComment: ("/*", "*/"),
                     stringDelimiters: "\"", capitalizedIsType: false),
            Language(name: "C", extensions: "c h",
                     keywords: cKeywords, builtins: "NULL true false bool size_t int8_t int16_t int32_t int64_t uint8_t uint16_t uint32_t uint64_t",
                     lineComments: ["//"], blockComment: ("/*", "*/"), prefixSigils: "#"),
            Language(name: "C++", extensions: "cpp cc cxx hpp hh hxx ino cu ipp tpp",
                     keywords: cppKeywords, builtins: "true false nullptr NULL std string vector size_t",
                     lineComments: ["//"], blockComment: ("/*", "*/"), prefixSigils: "#"),
            Language(name: "Objective-C", extensions: "m mm",
                     keywords: cKeywords + " id self super nil YES NO in out instancetype nonatomic atomic strong weak copy assign readonly readwrite nullable nonnull",
                     builtins: "Nil NULL true false",
                     lineComments: ["//"], blockComment: ("/*", "*/"), prefixSigils: "#@"),
            Language(name: "C#", extensions: "cs csx",
                     keywords: "abstract add allows as async await base break by case catch checked class const continue default delegate do else enum equals event explicit extern field finally fixed for foreach from get global goto group if implicit in init interface internal into is join let lock nameof namespace new not notnull on operator or and orderby out override params partial private protected public readonly record ref remove required return scoped sealed select set sizeof stackalloc static struct switch this throw try typeof unchecked unmanaged unsafe using value var virtual volatile when where while with yield",
                     builtins: "true false null bool byte char decimal double dynamic float int long nint nuint object sbyte short string uint ulong ushort void",
                     lineComments: ["//"], blockComment: ("/*", "*/"), tripleQuotes: true,
                     blockStrings: [("@\"", "\""), ("$@\"", "\""), ("@$\"", "\"")], prefixSigils: "#"),
            Language(name: "F#", extensions: "fs fsi fsx",
                     keywords: "abstract and as assert base begin class default delegate do done downcast downto elif else end exception extern finally fixed for fun function global if in inherit inline interface internal lazy let match member module mutable namespace new not of open or override private public rec return sig static struct then to try type upcast use val void when while with yield async task",
                     builtins: "true false null bool byte char decimal double float int int64 string unit list option seq array obj exn",
                     lineComments: ["//"], blockComment: ("(*", "*)"), stringDelimiters: "\"'", tripleQuotes: true,
                     multilineStrings: "\"", blockStrings: [("@\"", "\"")], charLiterals: true, extraIdentChars: "_'", prefixSigils: "#"),
            Language(name: "Visual Basic", extensions: "vb bas vbs",
                     keywords: "addhandler addressof alias and andalso as byref byval call case catch class const continue declare default delegate dim directcast do each else elseif end enum erase error event exit explicit finally for friend function get gettype global gosub goto handles if implements imports in inherits interface is isnot let lib like loop me mod module mustinherit mustoverride mybase myclass namespace new next not notinheritable notoverridable of on operator option optional or orelse overloads overridable overrides paramarray partial private property protected public raiseevent readonly redim resume return select set shadows shared static step stop strict structure sub synclock then throw to try trycast typeof until using wend when while with withevents writeonly xor async await",
                     builtins: "true false nothing boolean byte char date decimal double integer long object sbyte short single string uinteger ulong ushort variant",
                     lineComments: ["'"], stringDelimiters: "\"", backslashEscapes: false, caseInsensitive: true, prefixSigils: "#"),
            Language(name: "Go", extensions: "go",
                     keywords: "break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var",
                     builtins: "true false nil iota bool byte rune string int int8 int16 int32 int64 uint uint8 uint16 uint32 uint64 uintptr float32 float64 complex64 complex128 error any append cap close copy delete len make new panic print println recover",
                     lineComments: ["//"], blockComment: ("/*", "*/"),
                     stringDelimiters: "\"'`", capitalizedIsType: false),
            Language(name: "Go Module", extensions: "", fileNames: "go.mod go.work",
                     keywords: "module go toolchain require replace exclude retract use godebug tool",
                     lineComments: ["//"], capitalizedIsType: false, extraIdentChars: "_-./"),
            Language(name: "Rust", extensions: "rs",
                     keywords: "as async await break const continue crate dyn else enum extern fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait type unsafe use where while",
                     builtins: "true false Some None Ok Err i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f32 f64 bool char str String Vec Option Result Box",
                     lineComments: ["//"], blockComment: ("/*", "*/"),
                     stringDelimiters: "\"'", multilineStrings: "\"", blockStrings: [("r#\"", "\"#"), ("r##\"", "\"##")],
                     charLiterals: true, prefixSigils: "#"),
            Language(name: "Zig", extensions: "zig zon",
                     keywords: "addrspace align allowzero and anyframe anytype asm async await break callconv catch comptime const continue defer else enum errdefer error export extern fn for if inline linksection noalias noinline nosuspend opaque or orelse packed pub resume return struct suspend switch test threadlocal try union unreachable usingnamespace var volatile while",
                     builtins: "true false null undefined bool void type anyerror noreturn usize isize u8 u16 u32 u64 i8 i16 i32 i64 f16 f32 f64 comptime_int comptime_float",
                     lineComments: ["//"], charLiterals: true, prefixSigils: "@"),
            Language(name: "D", extensions: "d di",
                     keywords: cKeywords + " abstract alias align asm assert body cast catch class debug delegate delete deprecated export final finally foreach foreach_reverse function immutable import in interface invariant is lazy mixin module new nothrow out override package pragma private protected public pure ref scope shared super synchronized template this throw try typeid typeof unittest version with",
                     builtins: "true false null bool byte ubyte ushort uint ulong string wstring dstring size_t real",
                     lineComments: ["//"], blockComment: ("/*", "*/"), moreBlockComments: [("/+", "+/")],
                     stringDelimiters: "\"'`", prefixSigils: "@"),
            Language(name: "Java", extensions: "java",
                     keywords: "abstract assert break case catch class const continue default do else enum extends final finally for goto if implements import instanceof interface native new package private protected public return static strictfp super switch synchronized this throw throws transient try var void volatile while record sealed permits yield",
                     builtins: "true false null int long short byte char boolean float double String",
                     lineComments: ["//"], blockComment: ("/*", "*/"), tripleQuotes: true, prefixSigils: "@"),
            Language(name: "Kotlin", extensions: "kt kts",
                     keywords: "as break class continue do else for fun if in interface is object package return super this throw try typealias typeof val var when while by catch constructor data enum finally get import init internal lateinit open operator override private protected public sealed set suspend companion inline reified",
                     builtins: "true false null Int Long Short Byte Char Boolean Float Double String Unit Any Nothing",
                     lineComments: ["//"], blockComment: ("/*", "*/"), tripleQuotes: true, prefixSigils: "@"),
            Language(name: "Scala", extensions: "scala sc sbt",
                     keywords: "abstract case catch class def do else enum export extends extension final finally for forSome given if implicit import inline lazy match new object opaque open override package private protected return sealed super then this throw trait transparent try type using val var while with yield",
                     builtins: "true false null Int Long Short Byte Char Boolean Float Double String Unit Any AnyRef Nothing Option Some None",
                     lineComments: ["//"], blockComment: ("/*", "*/"), tripleQuotes: true, charLiterals: true, prefixSigils: "@"),
            Language(name: "Groovy", extensions: "groovy gradle gvy", fileNames: "Jenkinsfile",
                     keywords: "abstract as assert break case catch class const continue def default do else enum extends final finally for goto if implements import in instanceof interface native new package private protected public return static super switch synchronized this throw throws trait transient try var void volatile while pipeline agent stages stage steps post environment options parameters triggers when plugins dependencies repositories",
                     builtins: "true false null int long short byte char boolean float double String",
                     lineComments: ["//"], blockComment: ("/*", "*/"), tripleQuotes: true, prefixSigils: "@"),
            Language(name: "Dart", extensions: "dart",
                     keywords: "abstract as assert async await base break case catch class const continue covariant default deferred do else enum export extends extension external factory final finally for get hide if implements import in interface is late library mixin new on operator part required rethrow return sealed set show static super switch sync this throw try typedef var when while with yield",
                     builtins: "true false null void int double num bool String List Map Set Future Stream dynamic Object Never",
                     lineComments: ["//"], blockComment: ("/*", "*/"), tripleQuotes: true, extraIdentChars: "_$", prefixSigils: "@"),

            // PHP is code between tags: a file is HTML up to `<?php`
            Language(name: "PHP", extensions: "php phtml php3 php4 php5 php7 php8 phps inc ctp",
                     fileNames: "artisan .php-cs-fixer.dist.php .php_cs",
                     keywords: "abstract and array as break callable case catch class clone const continue declare default do echo else elseif empty enddeclare endfor endforeach endif endswitch endwhile enum exit die extends final finally fn for foreach function global goto if implements include include_once instanceof insteadof interface isset list match namespace new or print private protected public readonly require require_once return static switch throw trait try unset use var while xor yield from",
                     builtins: "true false null TRUE FALSE NULL True False Null self parent int float string bool void mixed never object iterable $this __CLASS__ __DIR__ __FILE__ __FUNCTION__ __LINE__ __METHOD__ __NAMESPACE__ __TRAIT__",
                     lineComments: ["//", "#"], blockComment: ("/*", "*/"),
                     stringDelimiters: "\"'`", multilineStrings: "\"'", heredocs: ["<<<"], variableSigils: "$",
                     markup: Markup(islands: [php, phpEcho] + phpShort, comment: ("<!--", "-->"), commentStopsIslands: false)),
            Language(name: "Blade", extensions: "blade.php",
                     blockComment: ("{{--", "--}}"), capitalizedIsType: false,
                     markup: Markup(islands: [Markup.Island(open: "{{--", close: "--}}", language: nil), Markup.Island(open: "@php", close: "@endphp", language: "PHP"),
                                              Markup.Island(open: "{!!", close: "!!}", language: "PHP"),
                                              Markup.Island(open: "{{", close: "}}", language: "PHP"), php, phpEcho] + phpShort,
                                    directives: "PHP", raw: [("@verbatim", "@endverbatim"), ("@php", "@endphp")])),
            Language(name: "Ruby", extensions: "rb rake gemspec ru podspec jbuilder",
                     fileNames: "Gemfile Rakefile Podfile Brewfile Vagrantfile Fastfile Appfile Guardfile Capfile Dangerfile .irbrc .pryrc",
                     keywords: "alias and begin break case class def defined? do else elsif end ensure for if in module next not or redo rescue retry return self super then undef unless until when while yield require require_relative attr_accessor attr_reader attr_writer",
                     builtins: "true false nil",
                     lineComments: ["#"], moreBlockComments: [("=begin", "=end")], heredocs: ["<<~", "<<-", "<<"], wordEndings: "?!", prefixSigils: "@:"),
            Language(name: "Crystal", extensions: "cr",
                     keywords: "abstract alias annotation as asm begin break case class def do else elsif end ensure enum extend for fun if in include instance_sizeof is_a? lib macro module next nil? of out pointerof private protected require rescue return select self sizeof struct super then type typeof uninitialized union unless until verbatim when while with yield getter setter property",
                     builtins: "true false nil",
                     lineComments: ["#"], heredocs: ["<<-"], charLiterals: true, wordEndings: "?!", prefixSigils: "@:"),
            Language(name: "Perl", extensions: "pl pm t cgi psgi", fileNames: "cpanfile",
                     keywords: "and cmp continue default do else elsif eq for foreach ge given gt if last le local lt my ne next no not or our package redo require return state sub unless until use when while x xor BEGIN END class method field",
                     builtins: "print printf say die warn bless ref shift push pop unshift splice map grep sort keys values each delete exists defined scalar join split open close chomp eval wantarray undef $_ @_ $self",
                     lineComments: ["#"], moreBlockComments: [("=", "=cut")],
                     heredocs: ["<<~", "<<"], variableSigils: "$@%"),
            Language(name: "Raku", extensions: "raku rakumod rakudoc p6 pm6",
                     keywords: "class role grammar module method submethod sub multi proto my our has state constant enum subset is does if elsif else unless with without for loop while until repeat given when default return last next redo use need require token rule regex and or not",
                     builtins: "say print put die warn True False Nil self $_ @_",
                     lineComments: ["#"], extraIdentChars: "_-", variableSigils: "$@%"),
            Language(name: "Lua", extensions: "lua luau rockspec", fileNames: ".luacheckrc",
                     keywords: "and break do else elseif end for function goto if in local not or repeat return then until while continue",
                     builtins: "true false nil self print pairs ipairs next type tostring tonumber require pcall xpcall error assert select setmetatable getmetatable string table math os io coroutine",
                     lineComments: ["--"], blockComment: ("--[[", "]]"), moreBlockComments: [("--[=[", "]=]"), ("--[==[", "]==]")],
                     blockStrings: [("[[", "]]"), ("[=[", "]=]"), ("[==[", "]==]")]),
            Language(name: "R", extensions: "r", fileNames: ".Rprofile",
                     keywords: "if else repeat while function for in next break library require source return",
                     builtins: "TRUE FALSE NULL NA NaN Inf T F c list data.frame vector matrix factor print",
                     lineComments: ["#"], stringDelimiters: "\"'`", multilineStrings: "\"'", capitalizedIsType: false,
                     extraIdentChars: "_."),
            Language(name: "Julia", extensions: "jl",
                     keywords: "abstract baremodule begin break catch const continue do else elseif end export finally for function global if import in isa let local macro module mutable primitive public quote return struct try type using where while",
                     builtins: "true false nothing missing Inf NaN pi",
                     lineComments: ["#"], blockComment: ("#=", "=#"), tripleQuotes: true, multilineStrings: "\"", charLiterals: true,
                     wordEndings: "!", prefixSigils: "@"),
            Language(name: "MATLAB", extensions: "matlab octave",
                     keywords: "break case catch classdef continue else elseif end events for function global if methods otherwise parfor persistent properties return spmd switch try while",
                     builtins: "true false pi Inf NaN zeros ones eye size length disp fprintf",
                     lineComments: ["%"], blockComment: ("%{", "%}"), backslashEscapes: false, capitalizedIsType: false),
            Language(name: "Elixir", extensions: "ex exs",
                     keywords: "after alias and case catch cond def defdelegate defexception defguard defguardp defimpl defmacro defmacrop defmodule defoverridable defp defprotocol defstruct describe do else end fn for if import in not or quote raise receive require rescue reraise setup super test throw try unless unquote use when with",
                     builtins: "true false nil self",
                     lineComments: ["#"], tripleQuotes: true, multilineStrings: "\"", wordEndings: "?!", prefixSigils: "@:"),
            Language(name: "Gleam", extensions: "gleam",
                     keywords: "as assert case const external fn if import let opaque panic pub todo type use",
                     builtins: "True False Nil Ok Error",
                     lineComments: ["//"], stringDelimiters: "\"", multilineStrings: "\"", prefixSigils: "@"),
            Language(name: "Erlang", extensions: "erl hrl", fileNames: "rebar.config",
                     keywords: "after and andalso band begin bnot bor bsl bsr bxor case catch cond div end fun if let maybe not of or orelse receive rem try when xor",
                     builtins: "true false undefined ok error self spawn",
                     lineComments: ["%"], multilineStrings: "\"", extraIdentChars: "_@", prefixSigils: "?"),
            Language(name: "Haskell", extensions: "hs lhs hsc",
                     keywords: "as case class data default deriving do else family forall foreign hiding if import in infix infixl infixr instance let mdo module newtype of pattern proc qualified rec then type via where",
                     builtins: "True False Nothing Just Left Right otherwise return pure",
                     lineComments: ["--"], blockComment: ("{-", "-}"), charLiterals: true, extraIdentChars: "_'"),
            Language(name: "Cabal", extensions: "cabal",
                     lineComments: ["--"], commentsStartLines: true, stringDelimiters: "\"", capitalizedIsType: false,
                     extraIdentChars: "_-", heads: .line),
            Language(name: "PureScript", extensions: "purs",
                     keywords: "ado as case class data derive do else false forall foreign hiding if import in infix infixl infixr instance let module newtype of then true type where",
                     lineComments: ["--"], blockComment: ("{-", "-}"), tripleQuotes: true, charLiterals: true, extraIdentChars: "_'"),
            Language(name: "Elm", extensions: "elm",
                     keywords: "as case effect else exposing if import in infix let module of port subscription then type where alias",
                     builtins: "True False Nothing Just Ok Err",
                     lineComments: ["--"], blockComment: ("{-", "-}"), tripleQuotes: true, charLiterals: true),
            Language(name: "OCaml", extensions: "ml mli mll mly",
                     keywords: "and as assert begin class constraint do done downto effect else end exception external for fun function functor if in include inherit initializer lazy let match method module mutable new nonrec object of open or private rec sig struct then to try type val virtual when while with",
                     builtins: "true false int float string char bool unit list array option ref None Some Ok Error",
                     blockComment: ("(*", "*)"), stringDelimiters: "\"'", multilineStrings: "\"", blockStrings: [("{|", "|}")],
                     charLiterals: true, extraIdentChars: "_'"),
            Language(name: "Reason", extensions: "re rei",
                     keywords: "and as assert constraint do else exception external for fun if in include lazy let module mutable nonrec of open private pub rec sig switch to try type when while",
                     builtins: "true false int float string char bool unit list array option ref None Some Ok Error",
                     lineComments: ["//"], blockComment: ("/*", "*/"), blockStrings: [("{|", "|}")], charLiterals: true),
            Language(name: "Clojure", extensions: "clj cljs cljc edn bb",
                     keywords: lispKeywords, builtins: "true false nil",
                     lineComments: [";"], stringDelimiters: "\"", multilineStrings: "\"",
                     extraIdentChars: "_-?!*>", prefixSigils: ":"),
            Language(name: "Lisp", extensions: "lisp lsp cl el asd", fileNames: ".emacs",
                     keywords: lispKeywords, builtins: "t nil",
                     lineComments: [";"], blockComment: ("#|", "|#"), stringDelimiters: "\"", multilineStrings: "\"",
                     capitalizedIsType: false, caseInsensitive: true, extraIdentChars: "_-?!*>", prefixSigils: ":&"),
            Language(name: "Scheme", extensions: "scm ss rkt sld",
                     keywords: lispKeywords,
                     lineComments: [";"], blockComment: ("#|", "|#"), stringDelimiters: "\"", multilineStrings: "\"",
                     capitalizedIsType: false, extraIdentChars: "_-?!*>", prefixSigils: "#"),
            Language(name: "Nim", extensions: "nim nims nimble",
                     keywords: "addr and as asm bind block break case cast concept const continue converter defer discard distinct div do elif else end enum except export finally for from func if import in include interface is isnot iterator let macro method mixin mod not notin object of or out proc ptr raise ref return shl shr static template try tuple type using var when while xor yield",
                     builtins: "true false nil int int8 int16 int32 int64 uint float float32 float64 bool char string seq array set echo result",
                     lineComments: ["#"], blockComment: ("#[", "]#"), tripleQuotes: true, charLiterals: true),
            Language(name: "Pascal", extensions: "pas pp dpr lpr",
                     keywords: "and array as asm begin case class const constructor destructor dispinterface div do downto else end except exports file finalization finally for function goto if implementation in inherited initialization inline interface is label library mod nil not object of on operator or out override packed private procedure program property protected public published raise record repeat resourcestring set shl shr then threadvar to try type unit until uses var virtual while with xor",
                     builtins: "true false integer boolean char byte word longint int64 real double single string ansistring widestring pointer result self",
                     lineComments: ["//"], blockComment: ("{", "}"), moreBlockComments: [("(*", "*)")],
                     stringDelimiters: "'", backslashEscapes: false, capitalizedIsType: false, caseInsensitive: true),
            Language(name: "Ada", extensions: "ada adb ads gpr",
                     keywords: "abort abs abstract accept access aliased all and array at begin body case constant declare delay delta digits do else elsif end entry exception exit for function generic goto if in interface is limited loop mod new not null of or others out overriding package pragma private procedure protected raise range record rem renames requeue return reverse select separate some subtype synchronized tagged task terminate then type until use when while with xor",
                     builtins: "true false integer natural positive float boolean character string",
                     lineComments: ["--"], charLiterals: true, backslashEscapes: false, capitalizedIsType: false, caseInsensitive: true),
            Language(name: "Fortran", extensions: "f for f77 f90 f95 f03 f08 fpp",
                     keywords: "allocatable allocate associate block call case class close common contains continue cycle data deallocate do elemental else elseif elsewhere end enddo endif endfunction endmodule endprogram endsubroutine entry enum equivalence exit extends external final format forall function go goto if implicit import in include inout inquire intent interface intrinsic kind module namelist none nullify only open operator optional out parameter pointer print private procedure program protected public pure read recursive result return save select stop subroutine target then to type use value where while write",
                     builtins: "integer real complex logical character double precision",
                     lineComments: ["!"], backslashEscapes: false, capitalizedIsType: false, caseInsensitive: true, prefixSigils: "#"),
            Language(name: "COBOL", extensions: "cob cbl cpy cobol",
                     keywords: "accept add call cancel close compute configuration continue copy data delete display divide division else end end-if end-perform end-evaluate end-read environment evaluate exit fd file file-control from giving go goback identification if initialize input input-output into inspect linkage merge move multiply not occurs of open output perform pic picture procedure program program-id read redefines release return rewrite run search section select sort start stop string subtract then through thru times to unstring until using value varying when with working-storage write",
                     builtins: "space spaces zero zeros zeroes high-value high-values low-value low-values true false",
                     lineComments: ["*>"], backslashEscapes: false, capitalizedIsType: false, caseInsensitive: true, extraIdentChars: "_-"),
            Language(name: "Solidity", extensions: "sol",
                     keywords: "abstract anonymous as assembly break calldata catch constant constructor continue contract delete do else emit enum error event external fallback final for from function if immutable import indexed interface internal is library mapping memory modifier new override payable pragma private public pure receive return returns revert storage struct super this throw transient try type unchecked using view virtual while",
                     builtins: "true false address bool string bytes bytes32 int int256 uint uint8 uint256 msg block tx wei gwei ether seconds minutes hours days weeks",
                     lineComments: ["//"], blockComment: ("/*", "*/"), extraIdentChars: "_$"),
            Language(name: "Haxe", extensions: "hx",
                     keywords: "abstract break case cast catch class continue default do dynamic else enum extends extern final for function if implements import in inline interface macro new operator overload override package private public return static switch this throw try typedef untyped using var while",
                     builtins: "true false null Int Float Bool String Void Dynamic Array",
                     lineComments: ["//"], blockComment: ("/*", "*/"), prefixSigils: "#@"),
            Language(name: "GDScript", extensions: "gd",
                     keywords: "and as assert await break breakpoint class class_name const continue elif else enum extends for func if in is match not or pass preload return self signal static super var void while yield",
                     builtins: "true false null PI TAU INF NAN int float bool String Vector2 Vector3 Array Dictionary Node print",
                     lineComments: ["#"], tripleQuotes: true, prefixSigils: "@$"),
            Language(name: "CoffeeScript", extensions: "coffee litcoffee",
                     keywords: "and await break by case catch class continue delete do else extends finally for from if import export in instanceof is isnt loop new not of or own return super switch then this throw try typeof unless until when while yield",
                     builtins: "true false null undefined yes no on off console window document",
                     lineComments: ["#"], blockComment: ("###", "###"), tripleQuotes: true, multilineStrings: "\"'",
                     extraIdentChars: "_$", prefixSigils: "@"),
            Language(name: "Assembly", extensions: "asm nasm",
                     keywords: "section segment global globl extern text data bss byte word dword qword ascii asciz align equ proc endp macro endm",
                     lineComments: [";", "//"], blockComment: ("/*", "*/"), capitalizedIsType: false, caseInsensitive: true, prefixSigils: ".%"),
            // What begins a comment depends on the processor (a `;` begins the next instruction on some), `/*` does everywhere
            Language(name: "GNU Assembly", extensions: "s",
                     keywords: "section global globl extern text data bss byte word long quad ascii asciz align p2align equ set macro endm type size",
                     lineComments: ["#", "//", ";"], blockComment: ("/*", "*/"), prefersBlockComment: true, capitalizedIsType: false, prefixSigils: ".%"),
            Language(name: "WebAssembly Text", extensions: "wat wast",
                     keywords: "module func param result local global memory table elem data import export type start block loop if then else end mut",
                     builtins: "i32 i64 f32 f64 v128 funcref externref",
                     lineComments: [";;"], blockComment: ("(;", ";)"), stringDelimiters: "\"", capitalizedIsType: false, extraIdentChars: "_.", variableSigils: "$"),
            Language(name: "LLVM IR", extensions: "ll",
                     keywords: "define declare global constant private internal external ret br switch call invoke load store alloca getelementptr add sub mul icmp fcmp phi select bitcast to align type label",
                     builtins: "void i1 i8 i16 i32 i64 float double ptr true false null undef",
                     lineComments: [";"], capitalizedIsType: false, extraIdentChars: "_.", variableSigils: "%@"),
            Language(name: "Verilog", extensions: "v vh sv svh",
                     keywords: "always always_comb always_ff always_latch and assign automatic begin bit break case casex casez class const constraint continue default defparam disable do else end endcase endclass endfunction endgenerate endinterface endmodule endpackage endtask enum extends final for forever function generate genvar if import initial inout input integer interface localparam logic modport module negedge new or output package parameter posedge real reg repeat return signed static struct task time typedef union unsigned virtual while wire",
                     lineComments: ["//"], blockComment: ("/*", "*/"), stringDelimiters: "\"", capitalizedIsType: false,
                     extraIdentChars: "_$", prefixSigils: "`"),
            Language(name: "VHDL", extensions: "vhd vhdl",
                     keywords: "abs access after alias all and architecture array assert attribute begin block body buffer bus case component configuration constant disconnect downto else elsif end entity exit file for function generate generic group guarded if impure in inertial inout is label library linkage literal loop map mod nand new next nor not null of on open or others out package port postponed procedure process pure range record register reject rem report return rol ror select severity shared signal sla sll sra srl subtype then to transport type unaffected units until use variable wait when while with xnor xor",
                     builtins: "true false bit boolean integer natural positive std_logic std_logic_vector signed unsigned rising_edge falling_edge",
                     lineComments: ["--"], charLiterals: true, backslashEscapes: false, capitalizedIsType: false, caseInsensitive: true),
            shader("GLSL", "glsl vert frag geom comp tesc tese", "attribute varying layout location binding precision highp mediump lowp"),
            shader("HLSL", "hlsl fx cginc shader", "cbuffer register technique pass numthreads groupshared"),
            shader("Metal", "metal", "using namespace template typename kernel vertex fragment device constant thread threadgroup constexpr"),
            shader("WGSL", "wgsl", "fn var let override alias loop continuing storage private workgroup function read write"),
            Language(name: "OpenSCAD", extensions: "scad",
                     keywords: "module function if else for let include use each", builtins: "true false undef PI",
                     lineComments: ["//"], blockComment: ("/*", "*/"), prefixSigils: "$"),

            Language(name: "Shell", extensions: "sh bash zsh fish ksh bats command envrc",
                     fileNames: ".zshrc .bashrc .zprofile .bash_profile .profile .zshenv .zlogin .bash_aliases .envrc PKGBUILD gradlew mvnw",
                     keywords: "if then else elif fi for while until do done case esac in function return local export readonly set unset source exit break continue select",
                     builtins: "echo print printf cd ls test true false read shift eval exec trap",
                     lineComments: ["#"], capitalizedIsType: false, extraIdentChars: "_-", prefixSigils: "$"),
            Language(name: "PowerShell", extensions: "ps1 psm1 psd1",
                     keywords: "begin break catch class continue data define do dynamicparam else elseif end enum exit filter finally for foreach from function hidden if in param process return static switch throw trap try until using var while",
                     builtins: "$true $false $null $_ $args $input $this $psscriptroot $env",
                     lineComments: ["#"], blockComment: ("<#", "#>"), multilineStrings: "\"'",
                     blockStrings: [("@\"\n", "\n\"@"), ("@'\n", "\n'@")], backslashEscapes: false,
                     caseInsensitive: true, extraIdentChars: "_-", variableSigils: "$"),
            Language(name: "Batch", extensions: "bat cmd",
                     keywords: "call cd choice cls copy defined del do echo else endlocal errorlevel exist exit for goto if in mkdir move not off on pause popd pushd rd ren rmdir set setlocal shift start title type xcopy equ neq lss leq gtr geq",
                     lineComments: ["REM", "rem", "::", "@REM", "@rem"], commentsStartLines: true, stringDelimiters: "\"", backslashEscapes: false,
                     capitalizedIsType: false, caseInsensitive: true, prefixSigils: ":"),
            Language(name: "Awk", extensions: "awk gawk",
                     keywords: "BEGIN END break case continue default delete do else exit for func function getline if in next nextfile print printf return switch while",
                     builtins: "NR NF FS OFS RS ORS FNR FILENAME length substr split gsub sub match sprintf tolower toupper",
                     lineComments: ["#"], stringDelimiters: "\"", capitalizedIsType: false, prefixSigils: "$"),
            Language(name: "Tcl", extensions: "tcl tk",
                     keywords: "after break catch continue else elseif error eval expr for foreach global if incr namespace package proc puts return set source switch then upvar uplevel variable while",
                     lineComments: ["#"], stringDelimiters: "\"", multilineStrings: "\"", capitalizedIsType: false, variableSigils: "$", colorsVariables: true),
            Language(name: "Vim Script", extensions: "vim", fileNames: ".vimrc _vimrc .gvimrc .exrc",
                     keywords: "augroup autocmd break call catch cnoremap command const continue def echo echom else elseif endfor endfunction endif endtry endwhile execute export finally for function highlight if import inoremap let map nmap nnoremap noremap onoremap return set setlocal silent syntax throw tnoremap try unlet vim9script vmap vnoremap while xnoremap",
                     lineComments: ["\"", "#"], commentsStartLines: true, capitalizedIsType: false),
            Language(name: "AppleScript", extensions: "applescript",
                     keywords: "about above after and as at before begin by considering contains continue copy div does else end equal error every exit from get given global if ignoring in into is it its local me mod my not of on or property prop repeat return returning script second set some tell the then third through thru timeout times to transaction true try until where while whose with without false",
                     lineComments: ["--", "#"], blockComment: ("(*", "*)"), stringDelimiters: "\"", capitalizedIsType: false),

            Language(name: "YAML", extensions: "yml yaml cff", fileNames: ".clang-format .clang-tidy .yamllint CITATION.cff",
                     builtins: "true false null yes no on off",
                     lineComments: ["#"], capitalizedIsType: false, extraIdentChars: "_-"),
            Language(name: "TOML", extensions: "toml", fileNames: "Cargo.lock poetry.lock uv.lock Pipfile Gopkg.lock",
                     builtins: "true false",
                     lineComments: ["#"], tripleQuotes: true, capitalizedIsType: false, extraIdentChars: "_-"),
            // The unquoted values of these can have any character in them, so only a `"` begins a string
            settings("INI", "ini inf reg", "", comments: [";", "#"]),
            settings("Config", "cfg conf cnf desktop gitconfig npmrc pylintrc service socket timer mount",
                     ".gitconfig .gitmodules .npmrc .editorconfig .flake8 .pylintrc .coveragerc .pypirc .curlrc .wgetrc",
                     comments: ["#", ";"]),
            settings("Xcode Config", "xcconfig", "", comments: ["//"]),
            settings("Properties", "properties", "gradle.properties .tool-versions", comments: ["#", "!"]),
            settings("Environment", "env",
                     ".env .flaskenv .dev.vars",
                     comments: ["#"]),
            Language(name: "Ignore List", extensions: "gitignore dockerignore npmignore eslintignore prettierignore gitattributes helmignore vercelignore",
                     fileNames: ".gitignore .dockerignore .npmignore .eslintignore .prettierignore .gitattributes .ignore .rgignore CODEOWNERS .git-blame-ignore-revs",
                     lineComments: ["#"], commentsStartLines: true, stringDelimiters: "", capitalizedIsType: false),
            Language(name: WebServer.nginx.rawValue, extensions: "nginx nginxconf",
                     builtins: "on off default_server ssl http2 http3 quic any all",
                     lineComments: ["#"], multilineStrings: "\"'", capitalizedIsType: false,
                     variableSigils: "$", colorsVariables: true, heads: .statement),
            Language(name: WebServer.apache.rawValue, extensions: "htaccess",
                     builtins: "on off all none any granted denied allow deny from env",
                     lineComments: ["#"], commentsStartLines: true, stringDelimiters: "\"", capitalizedIsType: false, caseInsensitive: true,
                     extraIdentChars: "_-", variableSigils: "%$", colorsVariables: true, heads: .line),
            Language(name: "Caddyfile", extensions: "caddyfile", fileNames: "Caddyfile",
                     lineComments: ["#"], stringDelimiters: "\"`", capitalizedIsType: false, extraIdentChars: "_-.", prefixSigils: "@", heads: .line),
            Language(name: "HAProxy", extensions: "haproxy", fileNames: "haproxy.cfg",
                     builtins: "if unless or", lineComments: ["#"], capitalizedIsType: false, extraIdentChars: "_-.", heads: .line),
            Language(name: "SSH Config", extensions: "", fileNames: "ssh_config sshd_config",
                     builtins: "yes no", lineComments: ["#"], commentsStartLines: true, stringDelimiters: "\"", capitalizedIsType: false, heads: .line),
            // Terraform and the other files written in HCL. The words of a block's head and the arguments that
            // mean something everywhere are keywords; `#` comes first because it is what toggling a comment
            // writes. A heredoc (<<EOT) is not known: what is in it is colored like the rest of the file (a quote
            // colors the rest of its line, a `/*` up to the next `*/`).
            Language(name: "Terraform", extensions: "tf tfvars hcl tofu nomad",
                     keywords: "terraform resource data variable output locals module provider backend required_providers required_version provisioner connection dynamic lifecycle moved import removed check for_each count depends_on for in if else endif endfor",
                     builtins: "true false null var local each self path string number bool list map set object tuple any optional",
                     lineComments: ["#", "//"], blockComment: ("/*", "*/"),
                     stringDelimiters: "\"", capitalizedIsType: false, extraIdentChars: "_-"),
            Language(name: "Bicep", extensions: "bicep bicepparam",
                     keywords: "targetScope resource module param var output existing for in if import using type func metadata",
                     builtins: "true false null string int bool object array",
                     lineComments: ["//"], blockComment: ("/*", "*/"), stringDelimiters: "'", tripleQuotes: true, capitalizedIsType: false, prefixSigils: "@"),
            Language(name: "Nix", extensions: "nix",
                     keywords: "assert else if in inherit let or rec then with import",
                     builtins: "true false null builtins",
                     lineComments: ["#"], blockComment: ("/*", "*/"), stringDelimiters: "\"", multilineStrings: "\"", blockStrings: [("''", "''")],
                     capitalizedIsType: false, extraIdentChars: "_-'"),
            Language(name: "Protocol Buffers", extensions: "proto",
                     keywords: "edition enum extend extensions import map message oneof option optional package public repeated required reserved returns rpc service stream syntax to weak",
                     builtins: "true false double float int32 int64 uint32 uint64 sint32 sint64 fixed32 fixed64 sfixed32 sfixed64 bool string bytes",
                     lineComments: ["//"], blockComment: ("/*", "*/")),
            Language(name: "Thrift", extensions: "thrift",
                     keywords: "const enum exception extends include namespace oneway optional required service struct throws typedef union",
                     builtins: "true false void bool byte i8 i16 i32 i64 double string binary list map set",
                     lineComments: ["//", "#"], blockComment: ("/*", "*/")),
            Language(name: "GraphQL", extensions: "graphql gql graphqls",
                     keywords: "directive enum extend fragment implements input interface mutation on query repeatable scalar schema subscription type union",
                     builtins: "true false null ID String Int Float Boolean",
                     lineComments: ["#"], stringDelimiters: "\"", tripleQuotes: true, prefixSigils: "@", variableSigils: "$", colorsVariables: true),
            Language(name: "Prisma", extensions: "prisma",
                     keywords: "datasource enum generator model type view", builtins: "true false null String Int BigInt Float Decimal Boolean DateTime Json Bytes",
                     lineComments: ["//"], stringDelimiters: "\"", prefixSigils: "@"),
            Language(name: "CUE", extensions: "cue",
                     keywords: "package import for in if let", builtins: "true false null string int float number bool bytes",
                     lineComments: ["//"], tripleQuotes: true, capitalizedIsType: false, prefixSigils: "#@"),
            Language(name: "Jsonnet", extensions: "jsonnet libsonnet",
                     keywords: "assert else error for function if import importstr in local self super tailstrict then", builtins: "true false null std",
                     lineComments: ["//", "#"], blockComment: ("/*", "*/"), blockStrings: [("|||", "|||")], capitalizedIsType: false, prefixSigils: "$"),

            // Tags, and what is between them
            Language(name: "HTML", extensions: "html htm xhtml shtml mjml",
                     blockComment: ("<!--", "-->"), capitalizedIsType: false,
                     markup: Markup(raw: [("<?php", "?>"), ("<?=", "?>")], commentStopsIslands: false)),
            // HTML as well, but a comment of HTML does not stop its `{$a}`. Its own one would be a text where another
            // program reads the file.
            Language(name: "Smarty", extensions: "tpl",
                     blockComment: ("<!--", "-->"), capitalizedIsType: false,
                     markup: Markup(raw: [("<?php", "?>"), ("<?=", "?>")], commentStopsIslands: false)),
            Language(name: "XML", extensions: "xml svg plist xsd xsl xslt xaml axaml storyboard xib entitlements resx wsdl rss atom csproj fsproj vbproj vcxproj props targets nuspec iml jrxml drawio xcscheme",
                     blockComment: ("<!--", "-->"), capitalizedIsType: false, markup: Markup(hasScripts: false)),
            Language(name: "Vue", extensions: "vue",
                     blockComment: ("<!--", "-->"), capitalizedIsType: false,
                     markup: Markup(islands: [Markup.Island(open: "{{", close: "}}", language: "TypeScript", inCode: false)])),
            Language(name: "Svelte", extensions: "svelte",
                     blockComment: ("<!--", "-->"), capitalizedIsType: false, markup: Markup(braces: "TypeScript")),
            Language(name: "Astro", extensions: "astro",
                     blockComment: ("<!--", "-->"), capitalizedIsType: false, markup: Markup(braces: "TSX", frontMatter: "TypeScript")),
            Language(name: "ERB", extensions: "erb rhtml",
                     blockComment: ("<%#", "%>"), capitalizedIsType: false,
                     markup: Markup(islands: [Markup.Island(open: "<%#", close: "%>", language: nil), Markup.Island(open: "<%=", close: "%>", language: "Ruby"),
                                              Markup.Island(open: "<%-", close: "%>", language: "Ruby"), Markup.Island(open: "<%", close: "%>", language: "Ruby")],
                                    commentStopsIslands: false)),
            Language(name: "EJS", extensions: "ejs",
                     blockComment: ("<%#", "%>"), capitalizedIsType: false,
                     markup: Markup(islands: [Markup.Island(open: "<%#", close: "%>", language: nil), Markup.Island(open: "<%=", close: "%>", language: "JavaScript"),
                                              Markup.Island(open: "<%-", close: "%>", language: "JavaScript"), Markup.Island(open: "<%", close: "%>", language: "JavaScript")],
                                    commentStopsIslands: false)),
            // `<%#` is no comment there but the code after it
            Language(name: "Eta", extensions: "eta",
                     blockComment: ("<!--", "-->"), capitalizedIsType: false,
                     markup: Markup(islands: [Markup.Island(open: "<%=", close: "%>", language: "JavaScript"), Markup.Island(open: "<%~", close: "%>", language: "JavaScript"),
                                              Markup.Island(open: "<%", close: "%>", language: "JavaScript")],
                                    commentStopsIslands: false)),
            Language(name: "JSP", extensions: "jsp jspf tag",
                     blockComment: ("<%--", "--%>"), capitalizedIsType: false,
                     markup: Markup(islands: [Markup.Island(open: "<%--", close: "--%>", language: nil), Markup.Island(open: "<%@", close: "%>", language: "Java"),
                                              Markup.Island(open: "<%=", close: "%>", language: "Java"), Markup.Island(open: "<%", close: "%>", language: "Java"),
                                              Markup.Island(open: "${", close: "}", language: "Java")])),
            Language(name: "EEx", extensions: "eex heex leex",
                     blockComment: ("<%!--", "--%>"), capitalizedIsType: false,
                     markup: Markup(islands: [Markup.Island(open: "<%!--", close: "--%>", language: nil), Markup.Island(open: "<%=", close: "%>", language: "Elixir"),
                                              Markup.Island(open: "<%", close: "%>", language: "Elixir")], braces: "Elixir")),
            Language(name: "Razor", extensions: "cshtml razor vbhtml",
                     blockComment: ("@*", "*@"), capitalizedIsType: false,
                     markup: Markup(islands: [Markup.Island(open: "@*", close: "*@", language: nil)], directives: "C#")),
            Language(name: "Mustache", extensions: "mustache",
                     blockComment: ("{{!", "}}"), capitalizedIsType: false,
                     markup: Markup(islands: [Markup.Island(open: "{{!", close: "}}", language: nil), Markup.Island(open: "{{", close: "}}", language: "Template")],
                                    commentStopsIslands: false)),
            Language(name: "Handlebars", extensions: "hbs handlebars",
                     blockComment: ("{{!--", "--}}"), capitalizedIsType: false,
                     markup: Markup(islands: [Markup.Island(open: "{{!--", close: "--}}", language: nil), Markup.Island(open: "{{!", close: "}}", language: nil),
                                              Markup.Island(open: "{{", close: "}}", language: "Template")])),
            Language(name: "Liquid", extensions: "liquid",
                     blockComment: ("{% comment %}", "{% endcomment %}"), capitalizedIsType: false,
                     markup: Markup(islands: [Markup.Island(open: "{% comment %}", close: "{% endcomment %}", language: nil),
                                              Markup.Island(open: "{%", close: "%}", language: "Template"), Markup.Island(open: "{{", close: "}}", language: "Template")],
                                    raw: [("{% raw %}", "{% endraw %}")])),
            // Twig, Jinja and Nunjucks, which are alike in what matters here
            Language(name: "Twig", extensions: "twig jinja jinja2 njk",
                     blockComment: ("{#", "#}"), capitalizedIsType: false,
                     markup: Markup(islands: [Markup.Island(open: "{#", close: "#}", language: nil), Markup.Island(open: "{%", close: "%}", language: "Template"),
                                              Markup.Island(open: "{{", close: "}}", language: "Template")],
                                    raw: [("{% raw %}", "{% endraw %}"), ("{% verbatim %}", "{% endverbatim %}")])),
            Language(name: "Template", extensions: "",
                     keywords: "and apply as assign autoescape block break by call capture case comment context continue cycle do each else elseif elsif embed endapply endautoescape endblock endcall endcapture endcase endcomment endembed endfilter endfor endif endmacro endraw endset endunless endwith extends filter for from if import in include is limit log lookup macro not only or partial raw render section set this unless use verbatim when with without",
                     builtins: "true false null none nil True False None loop",
                     capitalizedIsType: false, extraIdentChars: "_-", prefixSigils: "#/@"),
            Language(name: "Pug", extensions: "pug jade",
                     keywords: "append block case default doctype each else extends for if in include mixin prepend unless when while",
                     lineComments: ["//"], capitalizedIsType: false, extraIdentChars: "_-", prefixSigils: "+"),
            Language(name: "Haml", extensions: "haml slim",
                     lineComments: ["-#", "/"], commentsStartLines: true, capitalizedIsType: false, extraIdentChars: "_-", prefixSigils: "%:@"),

            // CSS has no comment that ends with its line: toggling one must not write `//`, which leaves the
            // rule in force. The languages built on CSS have it.
            Language(name: "CSS", extensions: "css pcss postcss wxss",
                     keywords: "important media import keyframes font-face supports",
                     blockComment: ("/*", "*/"),
                     capitalizedIsType: false, extraIdentChars: "_-", prefixSigils: "@"),
            Language(name: "SCSS", extensions: "scss sass",
                     keywords: "important media import keyframes font-face supports include mixin extend use forward",
                     lineComments: ["//"], blockComment: ("/*", "*/"),
                     capitalizedIsType: false, extraIdentChars: "_-", prefixSigils: "@$"),
            Language(name: "Less", extensions: "less",
                     keywords: "important media import keyframes font-face supports include mixin extend use forward",
                     lineComments: ["//"], blockComment: ("/*", "*/"),
                     capitalizedIsType: false, extraIdentChars: "_-", prefixSigils: "@$"),
            Language(name: "Stylus", extensions: "styl stylus",
                     keywords: "if else unless for in return import extend",
                     lineComments: ["//"], blockComment: ("/*", "*/"),
                     capitalizedIsType: false, extraIdentChars: "_-", prefixSigils: "@$"),
            Language(name: "SQL", extensions: "sql psql ddl dml plsql hql",
                     keywords: "select from where insert into values update set delete create table drop alter add column index view join inner left right outer full on as and or not null is in between like order by group having limit offset union all distinct case when then else end primary key foreign references default unique exists with returning begin commit rollback transaction",
                     builtins: "true false count sum avg min max coalesce integer int text varchar boolean date timestamp",
                     lineComments: ["--"], blockComment: ("/*", "*/"),
                     capitalizedIsType: false, caseInsensitive: true),

            Language(name: "Markdown", extensions: "md markdown mdx mdc mkd rmd qmd",
                     blockComment: ("<!--", "-->"), stringDelimiters: "`", capitalizedIsType: false),
            Language(name: "LaTeX", extensions: "tex sty cls ltx dtx",
                     lineComments: ["%"], stringDelimiters: "", capitalizedIsType: false, extraIdentChars: "@", prefixSigils: "\\"),
            Language(name: "BibTeX", extensions: "bib",
                     stringDelimiters: "\"", capitalizedIsType: false, extraIdentChars: "_-", prefixSigils: "@"),
            Language(name: "Typst", extensions: "typ",
                     keywords: "let set show import include if else for while in return context", builtins: "true false none auto",
                     lineComments: ["//"], blockComment: ("/*", "*/"), stringDelimiters: "\"`", capitalizedIsType: false, extraIdentChars: "_-", prefixSigils: "#"),
            Language(name: "Diff", extensions: "diff patch", stringDelimiters: "", capitalizedIsType: false, prefixSigils: "@"),
            Language(name: "Gherkin", extensions: "feature",
                     keywords: "Feature Rule Background Scenario Outline Template Examples Given When Then And But",
                     lineComments: ["#"], commentsStartLines: true, stringDelimiters: "\"", tripleQuotes: true, capitalizedIsType: false, prefixSigils: "@"),

            Language(name: "Dockerfile", extensions: "dockerfile containerfile", fileNames: "Dockerfile Containerfile",
                     keywords: "FROM RUN CMD LABEL EXPOSE ENV ADD COPY ENTRYPOINT VOLUME USER WORKDIR ARG ONBUILD STOPSIGNAL HEALTHCHECK SHELL AS",
                     lineComments: ["#"], capitalizedIsType: false, prefixSigils: "$"),
            Language(name: "Makefile", extensions: "mk mak", fileNames: "Makefile makefile GNUmakefile",
                     keywords: "ifeq ifneq ifdef ifndef else endif include define endef export override",
                     lineComments: ["#"], capitalizedIsType: false, prefixSigils: "$"),
            Language(name: "Just", extensions: "just", fileNames: "justfile Justfile .justfile",
                     keywords: "alias export import mod set if else", builtins: "true false",
                     lineComments: ["#"], stringDelimiters: "\"'`", tripleQuotes: true, capitalizedIsType: false, extraIdentChars: "_-", prefixSigils: "@"),
            Language(name: "CMake", extensions: "cmake", fileNames: "CMakeLists.txt",
                     keywords: "if elseif else endif foreach endforeach while endwhile function endfunction macro endmacro return break continue include find_package project cmake_minimum_required add_executable add_library add_subdirectory target_link_libraries target_include_directories target_compile_definitions set option install message",
                     builtins: "on off true false public private interface required version static shared and or not strequal matches",
                     lineComments: ["#"], moreBlockComments: [("#[[", "]]")], stringDelimiters: "\"", multilineStrings: "\"",
                     capitalizedIsType: false, caseInsensitive: true, extraIdentChars: "_-", prefixSigils: "$"),
            Language(name: "Starlark", extensions: "bzl bazel star", fileNames: "BUILD WORKSPACE Tiltfile",
                     keywords: "and break continue def elif else for if in lambda load not or pass return", builtins: "True False None",
                     lineComments: ["#"], tripleQuotes: true),
            Language(name: "Meson", extensions: "", fileNames: "meson.build meson_options.txt meson.options",
                     keywords: "if elif else endif foreach endforeach break continue and or not in", builtins: "true false meson",
                     lineComments: ["#"], stringDelimiters: "'", tripleQuotes: true, capitalizedIsType: false),
        ]
    }()
}

/// A web server, told by the name of its configuration file and by the folders the file is in: the files themselves are
/// called `default.conf` or `example.com` as a rule. The raw value is the name of its language.
package enum WebServer: String, Sendable {
    case nginx = "nginx", apache = "Apache"

    package static func of(_ path: String) -> WebServer? {
        let parts = path.split(separator: "/").suffix(4).map { $0.lowercased() }
        guard let last = parts.last else { return nil }
        let name = Language.withoutCopySuffix(last) ?? last
        if [".htaccess", ".htpasswd", "httpd.conf", "apache2.conf"].contains(name) { return .apache }
        if ["mime.types", "fastcgi_params", "fastcgi.conf", "proxy_params", "uwsgi_params", "scgi_params"].contains(name) { return .nginx }
        // The pages in such a folder, and its scripts, are none of the server's own
        let dot = name.dropFirst().lastIndex(of: ".")
        let isSite = parts.dropLast().last.map { ["sites-available", "sites-enabled"].contains($0) } ?? false
        guard isSite || dot.map({ [".conf", ".vhost", ".vhosts"].contains(name[$0...]) }) ?? false,
              !otherPrograms.contains(name) else { return nil }
        // In the name of the file the word is enough (my-nginx.conf). Apache's has other programs as well (apache-kafka).
        let words = Set(name.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        if words.contains("nginx") { return .nginx }
        if !words.isDisjoint(with: ["httpd", "apache2"]) || name == "apache.conf" { return .apache }
        if words.contains("apache"), !words.isDisjoint(with: ["vhost", "vhosts", "site", "sites", "ssl", "default"]) { return .apache }
        // A folder has to be called just that
        for folder in parts.dropLast().reversed() {
            if folder == "nginx" { return .nginx }
            if ["apache", "apache2", "httpd"].contains(folder) { return .apache }
        }
        return isSite ? .nginx : nil
    }

    /// What is kept next to a web server's files, in the folder of its container as a rule
    private static let otherPrograms: Set<String> = ["redis.conf", "sentinel.conf", "postgresql.conf", "pg_hba.conf", "supervisord.conf",
                                                     "supervisor.conf", "php-fpm.conf", "www.conf", "logrotate.conf"]
}
