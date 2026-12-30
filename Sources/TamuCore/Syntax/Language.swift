import Foundation

/// A language definition. The lexer (`Lexer`) works from this table alone.
/// To support a new language, add one entry to `Language.all`.
package struct Language: Sendable {
    package let name: String
    package let extensions: Set<String>
    package var fileNames: Set<String> = []
    package var keywords: Set<String> = []
    /// Built-in types, constants and the like (including true/false/nil)
    package var builtins: Set<String> = []
    package var lineComments: [String] = []
    package var blockComment: (open: String, close: String)? = nil
    package var stringDelimiters: Set<Character> = ["\"", "'"]
    /// Multi-line strings in """ / '''
    package var tripleQuotes = false
    /// Color identifiers that start with an uppercase letter as types
    package var capitalizedIsType = true
    /// Match keywords case-insensitively (SQL and the like)
    package var caseInsensitive = false
    /// Extra characters allowed in identifiers ($, - and so on)
    package var extraIdentChars: Set<Character> = ["_"]
    /// Sigils that prefix an identifier (Swift's @attribute, C's #include, …). The sigil and the word together count as a keyword
    package var prefixSigils: Set<Character> = []

    package static let plainText = Language(name: "Plain Text", extensions: [], stringDelimiters: [], capitalizedIsType: false)

    package static func detect(_ url: URL) -> Language {
        let ext = url.pathExtension.lowercased()
        let file = url.lastPathComponent
        return all.first { $0.fileNames.contains(file) || $0.extensions.contains(ext) } ?? .plainText
    }

    private static func words(_ s: String) -> Set<String> {
        Set(s.split(whereSeparator: \.isWhitespace).map(String.init))
    }

    package static let all: [Language] = {
        let cKeywords = "auto break case char const continue default do double else enum extern float for goto if inline int long register restrict return short signed sizeof static struct switch typedef union unsigned void volatile while"
        let cppKeywords = cKeywords + " alignas alignof and bool catch class concept constexpr consteval co_await co_return co_yield decltype delete explicit export friend mutable namespace new noexcept not operator or override private protected public requires static_assert template this thread_local throw try typeid typename using virtual final import module"
        let jsKeywords = "async await break case catch class const continue debugger default delete do else export extends finally for from function if import in instanceof let new of return static super switch this throw try typeof var void while with yield get set as"
        let tsExtra = " abstract declare enum implements interface keyof namespace private protected public readonly type satisfies is infer"

        return [
            Language(name: "Swift", extensions: ["swift"], fileNames: ["Package.swift"],
                     keywords: words("actor any associatedtype async await break case catch class continue convenience default defer deinit didSet do dynamic else enum extension fallthrough fileprivate final for func get guard if import in indirect init inout internal is isolated lazy let mutating nonisolated nonmutating open operator optional override package private protocol public repeat required rethrows return self Self set some static struct subscript super switch throw throws try typealias unowned var weak where while willSet consume borrowing consuming"),
                     builtins: words("true false nil"),
                     lineComments: ["//"], blockComment: ("/*", "*/"),
                     stringDelimiters: ["\""], tripleQuotes: true, prefixSigils: ["@", "#"]),
            Language(name: "Python", extensions: ["py", "pyi", "pyw"],
                     keywords: words("and as assert async await break class continue def del elif else except finally for from global if import in is lambda match case nonlocal not or pass raise return try while with yield"),
                     builtins: words("True False None self cls int str float bool list dict set tuple bytes object type len range print isinstance super"),
                     lineComments: ["#"], tripleQuotes: true, capitalizedIsType: true, prefixSigils: ["@"]),
            Language(name: "JavaScript", extensions: ["js", "mjs", "cjs", "jsx"],
                     keywords: words(jsKeywords), builtins: words("true false null undefined NaN Infinity console window document globalThis"),
                     lineComments: ["//"], blockComment: ("/*", "*/"),
                     stringDelimiters: ["\"", "'", "`"], extraIdentChars: ["_", "$"]),
            Language(name: "TypeScript", extensions: ["ts", "mts", "cts", "tsx"],
                     keywords: words(jsKeywords + tsExtra), builtins: words("true false null undefined string number boolean any unknown never void object symbol bigint console"),
                     lineComments: ["//"], blockComment: ("/*", "*/"),
                     stringDelimiters: ["\"", "'", "`"], extraIdentChars: ["_", "$"], prefixSigils: ["@"]),
            Language(name: "JSON", extensions: ["json", "jsonc", "json5"],
                     builtins: words("true false null"),
                     lineComments: ["//"], blockComment: ("/*", "*/"),
                     stringDelimiters: ["\""], capitalizedIsType: false),
            Language(name: "C", extensions: ["c", "h"],
                     keywords: words(cKeywords), builtins: words("NULL true false bool size_t int8_t int16_t int32_t int64_t uint8_t uint16_t uint32_t uint64_t"),
                     lineComments: ["//"], blockComment: ("/*", "*/"), prefixSigils: ["#"]),
            Language(name: "C++", extensions: ["cpp", "cc", "cxx", "hpp", "hh", "hxx"],
                     keywords: words(cppKeywords), builtins: words("true false nullptr NULL std string vector size_t"),
                     lineComments: ["//"], blockComment: ("/*", "*/"), prefixSigils: ["#"]),
            Language(name: "Objective-C", extensions: ["m", "mm"],
                     keywords: words(cKeywords + " id self super nil YES NO in out instancetype nonatomic atomic strong weak copy assign readonly readwrite nullable nonnull"),
                     builtins: words("YES NO nil Nil NULL true false"),
                     lineComments: ["//"], blockComment: ("/*", "*/"), prefixSigils: ["#", "@"]),
            Language(name: "Go", extensions: ["go"],
                     keywords: words("break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var"),
                     builtins: words("true false nil iota bool byte rune string int int8 int16 int32 int64 uint uint8 uint16 uint32 uint64 uintptr float32 float64 complex64 complex128 error any append cap close copy delete len make new panic print println recover"),
                     lineComments: ["//"], blockComment: ("/*", "*/"),
                     stringDelimiters: ["\"", "'", "`"], capitalizedIsType: false),
            Language(name: "Rust", extensions: ["rs"],
                     keywords: words("as async await break const continue crate dyn else enum extern fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait type unsafe use where while"),
                     builtins: words("true false Some None Ok Err i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f32 f64 bool char str String Vec Option Result Box"),
                     lineComments: ["//"], blockComment: ("/*", "*/"),
                     stringDelimiters: ["\""], prefixSigils: ["#"]),
            Language(name: "Java", extensions: ["java"],
                     keywords: words("abstract assert break case catch class const continue default do else enum extends final finally for goto if implements import instanceof interface native new package private protected public return static strictfp super switch synchronized this throw throws transient try var void volatile while record sealed permits yield"),
                     builtins: words("true false null int long short byte char boolean float double String"),
                     lineComments: ["//"], blockComment: ("/*", "*/"), tripleQuotes: true, prefixSigils: ["@"]),
            Language(name: "Kotlin", extensions: ["kt", "kts"],
                     keywords: words("as break class continue do else for fun if in interface is object package return super this throw try typealias typeof val var when while by catch constructor data enum finally get import init internal lateinit open operator override private protected public sealed set suspend companion inline reified"),
                     builtins: words("true false null Int Long Short Byte Char Boolean Float Double String Unit Any Nothing"),
                     lineComments: ["//"], blockComment: ("/*", "*/"), tripleQuotes: true, prefixSigils: ["@"]),
            Language(name: "Ruby", extensions: ["rb", "rake", "gemspec"], fileNames: ["Gemfile", "Rakefile"],
                     keywords: words("alias and begin break case class def defined? do else elsif end ensure for if in module next not or redo rescue retry return self super then undef unless until when while yield require require_relative attr_accessor attr_reader attr_writer"),
                     builtins: words("true false nil"),
                     lineComments: ["#"], prefixSigils: ["@", ":"]),
            Language(name: "Shell", extensions: ["sh", "bash", "zsh", "fish"], fileNames: [".zshrc", ".bashrc", ".zprofile", ".bash_profile"],
                     keywords: words("if then else elif fi for while until do done case esac in function return local export readonly set unset source exit break continue select"),
                     builtins: words("echo print printf cd ls test true false read shift eval exec trap"),
                     lineComments: ["#"], capitalizedIsType: false, extraIdentChars: ["_", "-"], prefixSigils: ["$"]),
            Language(name: "YAML", extensions: ["yml", "yaml"],
                     builtins: words("true false null yes no on off"),
                     lineComments: ["#"], capitalizedIsType: false, extraIdentChars: ["_", "-"]),
            Language(name: "TOML", extensions: ["toml"],
                     builtins: words("true false"),
                     lineComments: ["#"], tripleQuotes: true, capitalizedIsType: false, extraIdentChars: ["_", "-"]),
            // Terraform and the other files written in HCL. The words of a block's head and the arguments that
            // mean something everywhere are keywords; `#` comes first because it is what toggling a comment
            // writes. A heredoc (<<EOT) is not known: what is in it is colored like the rest of the file (a quote
            // colors the rest of its line, a `/*` up to the next `*/`).
            Language(name: "Terraform", extensions: ["tf", "tfvars", "hcl", "tofu"],
                     keywords: words("terraform resource data variable output locals module provider backend required_providers required_version provisioner connection dynamic lifecycle moved import removed check for_each count depends_on for in if else endif endfor"),
                     builtins: words("true false null var local each self path string number bool list map set object tuple any optional"),
                     lineComments: ["#", "//"], blockComment: ("/*", "*/"),
                     stringDelimiters: ["\""], capitalizedIsType: false, extraIdentChars: ["_", "-"]),
            Language(name: "HTML", extensions: ["html", "htm", "xml", "svg", "plist", "vue"],
                     blockComment: ("<!--", "-->"), capitalizedIsType: false, extraIdentChars: ["_", "-"]),
            // CSS has no comment that ends with its line: toggling one must not write `//`, which leaves the
            // rule in force. The languages built on CSS have it.
            Language(name: "CSS", extensions: ["css"],
                     keywords: words("important media import keyframes font-face supports"),
                     blockComment: ("/*", "*/"),
                     capitalizedIsType: false, extraIdentChars: ["_", "-"], prefixSigils: ["@"]),
            Language(name: "SCSS", extensions: ["scss", "sass"],
                     keywords: words("important media import keyframes font-face supports include mixin extend use forward"),
                     lineComments: ["//"], blockComment: ("/*", "*/"),
                     capitalizedIsType: false, extraIdentChars: ["_", "-"], prefixSigils: ["@", "$"]),
            Language(name: "Less", extensions: ["less"],
                     keywords: words("important media import keyframes font-face supports include mixin extend use forward"),
                     lineComments: ["//"], blockComment: ("/*", "*/"),
                     capitalizedIsType: false, extraIdentChars: ["_", "-"], prefixSigils: ["@", "$"]),
            Language(name: "SQL", extensions: ["sql"],
                     keywords: words("select from where insert into values update set delete create table drop alter add column index view join inner left right outer full on as and or not null is in between like order by group having limit offset union all distinct case when then else end primary key foreign references default unique exists with returning begin commit rollback transaction"),
                     builtins: words("true false count sum avg min max coalesce integer int text varchar boolean date timestamp"),
                     lineComments: ["--"], blockComment: ("/*", "*/"),
                     capitalizedIsType: false, caseInsensitive: true),
            Language(name: "Markdown", extensions: ["md", "markdown"],
                     blockComment: ("<!--", "-->"), stringDelimiters: ["`"], capitalizedIsType: false),
            Language(name: "Dockerfile", extensions: ["dockerfile"], fileNames: ["Dockerfile", "Containerfile"],
                     keywords: words("FROM RUN CMD LABEL EXPOSE ENV ADD COPY ENTRYPOINT VOLUME USER WORKDIR ARG ONBUILD STOPSIGNAL HEALTHCHECK SHELL AS"),
                     lineComments: ["#"], capitalizedIsType: false, prefixSigils: ["$"]),
            Language(name: "Makefile", extensions: ["mk"], fileNames: ["Makefile", "makefile", "GNUmakefile"],
                     keywords: words("ifeq ifneq ifdef ifndef else endif include define endef export override"),
                     lineComments: ["#"], capitalizedIsType: false, prefixSigils: ["$"]),
        ]
    }()
}
