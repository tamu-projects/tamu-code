import Foundation
import Testing
import TamuCore

private func kinds(_ code: String, _ ext: String) -> [(String, TokenKind)] {
    kinds(code, in: Language.detect(URL(fileURLWithPath: "x.\(ext)")))
}

private func kinds(_ code: String, in lang: Language) -> [(String, TokenKind)] {
    let ns = code as NSString
    return Lexer.tokenize(code, language: lang).map { (ns.substring(with: $0.range), $0.kind) }
}

@Suite struct LexerTests {
    @Test func swiftBasics() {
        let t = kinds(#"@MainActor func f() -> Int { let s = "a\"b" // c"# + "\nreturn 42 }", "swift")
        #expect(t.contains { $0 == ("@MainActor", .keyword) })
        #expect(t.contains { $0 == ("func", .keyword) })
        #expect(t.contains { $0 == ("f", .function) })
        #expect(t.contains { $0 == ("Int", .type) })
        #expect(t.contains { $0 == (#""a\"b""#, .string) })
        #expect(t.contains { $0 == ("// c", .comment) })
        #expect(t.contains { $0 == ("42", .number) })
    }

    @Test func pythonTripleQuoteSpansLines() {
        let t = kinds("x = \"\"\"a\nb\"\"\"\ndef g(): pass", "py")
        #expect(t.contains { $0 == ("\"\"\"a\nb\"\"\"", .string) })
        #expect(t.contains { $0 == ("def", .keyword) })
    }

    @Test func blockCommentAndUnterminatedString() {
        let t = kinds("/* a\nb */ const s = 'oops\nlet", "js")
        #expect(t.first! == ("/* a\nb */", .comment))
        #expect(t.contains { $0 == ("'oops", .string) }) // cut at the newline; does not leak into the next line
        #expect(t.contains { $0 == ("let", .keyword) })
    }

    @Test func sqlIsCaseInsensitive() {
        let t = kinds("SELECT id FROM users -- x", "sql")
        #expect(t.map(\.1) == [.keyword, .keyword, .comment])
    }

    @Test func identifiersInsideWordsAreNotNumbersOrKeywords() {
        let t = kinds("var1 = iffy + x2", "py")
        #expect(t.isEmpty)
    }

    @Test func terraformFilesAreRead() {
        for name in ["main.tf", "terraform.tfvars", ".terraform.lock.hcl", "/infra/modules/vpc/variables.tf"] {
            #expect(Language.detect(URL(fileURLWithPath: name)).name == "Terraform", "\(name)")
        }
        let language = Language.detect(URL(fileURLWithPath: "main.tf"))
        // Toggling a comment writes the first of them
        #expect(language.lineComments.first == "#")

        let code = """
        # a comment
        resource "aws_instance" "web" { // another
          count         = var.enabled ? 2 : 0
          instance-type = lookup(local.sizes, "web", "t3.micro")
          tags          = { Name = "web-${count.index}" } /* block
          comment */
          enabled = true
        }
        """
        let t = kinds(code, "tf")
        #expect(t.contains { $0 == ("# a comment", .comment) })
        #expect(t.contains { $0 == ("// another", .comment) })
        #expect(t.contains { $0 == ("/* block\n  comment */", .comment) })
        #expect(t.contains { $0 == ("resource", .keyword) })
        #expect(t.contains { $0 == ("count", .keyword) })
        #expect(t.contains { $0 == ("\"aws_instance\"", .string) })
        #expect(t.contains { $0 == ("\"web-${count.index}\"", .string) })
        #expect(t.contains { $0 == ("var", .builtin) })
        #expect(t.contains { $0 == ("local", .builtin) })
        #expect(t.contains { $0 == ("true", .builtin) })
        #expect(t.contains { $0 == ("lookup", .function) })
        #expect(t.contains { $0 == ("2", .number) })
        // A name with a hyphen is one word, and a capital does not make a type
        #expect(!t.contains { $0.0 == "type" || $0.0 == "Name" })

        // A heredoc is not known. A quote in it colors no more than the rest of its line.
        let heredoc = kinds("policy = <<EOT\n  say \"hi\n  resource\nEOT\nvariable \"x\" {}", "tf")
        #expect(heredoc.contains { $0 == ("\"hi", .string) })
        #expect(heredoc.contains { $0 == ("variable", .keyword) })
        #expect(heredoc.contains { $0 == ("\"x\"", .string) })
    }

    // MARK: - Languages in one another

    @Test func phpIsReadBetweenItsMarksAndTheRestAsHTML() {
        let t = kinds("""
        <p class="a">It's</p>
        <?php
        #[Attribute] // it's a comment ?><b>on</b><?php
        final class User { public ?string $class = null; } # note
        return $this->list($id)->print("a
        b") ?? self::find(1);
        ?>
        <a href="<?= $url ?>/x">don't</a>
        <script>if (a < b) { f(<?= json_encode($x) ?>) }</script>
        """, "php")
        // Outside the marks an apostrophe is text
        #expect(!t.contains { $0.1 == .string && $0.0.hasPrefix("'") })
        #expect(t.contains { $0 == ("p", .keyword) })
        #expect(t.contains { $0 == ("class", .builtin) })
        #expect(t.contains { $0 == ("<?php", .keyword) })
        #expect(t.contains { $0 == ("Attribute", .type) })
        // The end of the code also ends the comment
        #expect(t.contains { $0 == ("// it's a comment ", .comment) })
        #expect(t.contains { $0 == ("b", .keyword) })
        #expect(t.contains { $0 == ("# note", .comment) })
        #expect(t.contains { $0 == ("$this", .builtin) })
        // A variable is none of the keywords, whatever it is called, and neither is a member
        #expect(!t.contains { $0.0 == "$class" })
        #expect(t.contains { $0 == ("list", .function) })
        #expect(t.contains { $0 == ("print", .function) })
        #expect(t.contains { $0 == ("\"a\nb\"", .string) })
        #expect(t.contains { $0 == ("/x\"", .string) })
        #expect(t.contains { $0 == ("if", .keyword) })
        #expect(t.contains { $0 == ("json_encode", .function) })
        // Its name counts in any case; another word is none
        #expect(kinds("<?PHP return 'a'; ?><p>it's", "php").map(\.0) == ["<?PHP", "return", "'a'", "?>", "p"])
        #expect(kinds("<?Php return 1;", "blade.php").contains { $0 == ("return", .keyword) })
    }

    @Test func aHeredocEndsWithItsName() {
        let php = kinds("<?php\n$a = <<<SQL\n  it's SQLX\n  SQL;\nreturn 1;", "php")
        #expect(php.contains { $0 == ("  it's SQLX\n  SQL", .string) })
        #expect(php.contains { $0 == ("return", .keyword) })
        // The rest of the line it begins on is code
        let ruby = kinds("run(<<~EOS, 12)\n  it's\nEOS\nputs x if y", "rb")
        #expect(ruby.contains { $0 == ("12", .number) })
        #expect(ruby.contains { $0 == ("  it's\nEOS", .string) })
        #expect(ruby.contains { $0 == ("if", .keyword) })
        // Without a sign its end stands at the start of a line, alone on it
        let plain = kinds("text = <<EOF\n  it's\n  EOF\nEOF.x\nEOF\nputs x if y", "rb")
        #expect(plain.contains { $0 == ("  it's\n  EOF\nEOF.x\nEOF", .string) })
        #expect(plain.contains { $0 == ("if", .keyword) })
        #expect(kinds("print OUT<<EOF;\nit's\nEOF\nif (1)", "pl").suffix(2).map(\.0) == ["if", "1"])
        // What only shifts or adds is none
        for code in ["a << b", "a <<B", "1 << 2", "list << 'x'", "class A << self"] {
            #expect(kinds(code + "\nputs 'q' if y", "rb").suffix(2).map(\.0) == ["'q'", "if"], "\(code)")
        }
    }

    @Test func bladeReadsItsDirectivesAndBraces() {
        #expect(Language.detect(URL(fileURLWithPath: "a.blade.php")).name == "Blade")
        let t = kinds("""
        {{-- it's --}}
        @if ($user->can(')') && count($x) > 1)
        <p class="a {{ $user->name }}">Don't mail me@example.com {!! $html !!}</p>
        @endif
        """, "blade.php")
        #expect(t.contains { $0 == ("{{-- it's --}}", .comment) })
        #expect(t.contains { $0 == ("@if", .keyword) })
        #expect(t.contains { $0 == ("')'", .string) })
        #expect(t.contains { $0 == ("1", .number) })
        #expect(t.contains { $0 == ("p", .keyword) })
        #expect(t.contains { $0 == ("@endif", .keyword) })
        #expect(!t.contains { $0.0 == "@example" })
    }

    @Test func scriptsAndStylesAreReadInTheirLanguage() {
        let t = kinds("""
        <script setup lang="ts">interface P { a: number } const s = '</b>'</script>
        <template><div :class="x">{{ a ? 'on' : 1 }} it's</div></template>
        <style lang="scss">.a { // note
        color: $x }</style>
        """, "vue")
        #expect(t.contains { $0 == ("interface", .keyword) })
        #expect(t.contains { $0 == ("number", .builtin) })
        #expect(t.contains { $0 == ("'on'", .string) })
        #expect(t.contains { $0 == ("// note", .comment) })
        #expect(t.contains { $0 == ("$x", .keyword) })
        #expect(t.filter { $0.0 == "template" }.count == 2)
        // What is in it is data, not code
        #expect(kinds("<script type=\"application/json\">{\"a\": true}</script>", "html").contains { $0 == ("true", .builtin) })
        #expect(!kinds("<script type=\"text/x-template\">if (a) return</script>", "html").contains { $0.0 == "return" })
    }

    @Test func bracesInMarkupHoldCode() {
        let svelte = kinds("{#if n > 1}<p on:click={() => { n += 2 }}>It's {f(n)}</p>{:else}none{/if}", "svelte")
        #expect(svelte.contains { $0 == ("#if", .keyword) })
        #expect(svelte.contains { $0 == ("2", .number) })
        #expect(svelte.contains { $0 == ("f", .function) })
        #expect(svelte.contains { $0 == ("/if", .keyword) })
        #expect(!svelte.contains { $0.1 == .string })
        let astro = kinds("---\nconst a = 'x'\n---\n<ul>{a.map(i => <li>{i} it's</li>)}</ul><p>don't</p>", "astro")
        #expect(astro.contains { $0 == ("const", .keyword) })
        #expect(astro.filter { $0.0 == "li" }.count == 2)
        #expect(astro.filter { $0.0 == "p" }.count == 2)
        #expect(astro.filter { $0.1 == .string }.map(\.0) == ["'x'"])
    }

    // MARK: - JSX

    @Test func tagsInCodeAreRead() {
        let t = kinds("""
        return (
          <>
            {/* it's a note */}
            <Menu.Item key={n} title="it's" onClick={() => { set(n + 1) }} {...rest}>
              Don't return {items.map(i => <li>{i ? <b>yes</b> : 'no'}</li>)} class
            </Menu.Item>
            <br/>
          </>
        )
        const after = 'ok'
        """, "tsx")
        #expect(t.filter { $0.1 == .type }.map(\.0) == ["Menu.Item", "Menu.Item"])
        #expect(t.filter { $0.0 == "li" }.count == 2)
        #expect(t.contains { $0 == ("title", .builtin) })
        #expect(t.contains { $0 == ("/* it's a note */", .comment) })
        #expect(t.filter { $0.1 == .string }.map(\.0) == ["\"it's\"", "'no'", "'ok'"])
        // The text of an element is no code
        #expect(t.filter { $0.0 == "return" }.count == 1)
        #expect(!t.contains { $0.0 == "class" })
        #expect(t.contains { $0 == ("const", .keyword) })
    }

    /// What only looks like a tag must not turn the rest of the file into its text
    @Test func aComparisonATypeAndAnUnfinishedTagAreNoElements() {
        for start in ["const f = <T,>(x: T) => x", "const f = <T extends object>(x: T) => x", "type F = <T>(x: T) => T", "if (a < b && c > d) {}",
                      "const x = <div className=\"a\">", "s.replace(/<b>/g, '')", "const r = /['\"<i>/]/", "const h = n / 2 / 3"] {
            for ext in ["tsx", "js"] {
                let t = kinds(start + "\nconst s = 'it' // note", ext)
                #expect(t.suffix(3).map(\.0) == ["const", "'it'", "// note"], "\(start) \(ext)")
            }
        }
        // In TypeScript without tags it is a cast
        #expect(kinds("const a = <Foo>b; const s = 'it'", "ts").last! == ("'it'", .string))
    }

    /// A tag whose `>` is not typed yet, and a comparison that looks like one, end where no attribute can stand
    @Test func aTagThatIsStillBeingWrittenEndsWithIt() {
        let after = "\nconst after = 'it'\nfunction next() { return true }"
        for start in ["const e = <Panel", "const e = <Panel title=\"a\"", "const e = <Panel a={b}", "const e = <Panel title=", "const e = <Panel title",
                      "if (i++<limit && ready) run()", "return </div", "const e = <div>a</div"] {
            for ext in ["tsx", "js"] {
                let t = kinds(start + after, ext).suffix(6)
                #expect(t.map(\.0) == ["const", "'it'", "function", "next", "return", "true"], "\(start) \(ext)")
                #expect(t.map(\.1) == [.keyword, .string, .keyword, .function, .keyword, .builtin], "\(start) \(ext)")
            }
        }
        // The next statement can also be a call or an assignment
        #expect(kinds("const e = <Panel\nrun('a')", "tsx").suffix(2).map(\.1) == [.function, .string])
        #expect(kinds("const e = <Panel\nx = 5; let s", "tsx").suffix(2).map(\.0) == ["5", "let"])
        // Inside another element, whose content goes on
        #expect(kinds("const e = <div>\n  <Panel\n</div>\nconst s = 'it'", "tsx").suffix(3).map(\.0) == ["div", "const", "'it'"])
        #expect(kinds("const a = <p>\nfor more, see\nif you don't\n</p>\nconst s = 'it'", "tsx").suffix(3).map(\.0) == ["p", "const", "'it'"])
        #expect(kinds("const e = <a b=\"x\n  y\">it's</a>\nconst z = 1", "tsx").suffix(3).map(\.0) == ["a", "const", "1"])
        // The head of a function with a space in it
        #expect(kinds("type F = <T> (x: T) => T; const s = 'x'; const e = <T>ok</T>", "tsx").filter { $0.0 == "const" }.count == 2)
        // Attributes that begin with a dollar sign
        #expect(kinds("const e = <div><Row $d=\"x\" $e>in</Row>it's</div>\nconst s = 1", "tsx").filter { $0.1 == .builtin }.map(\.0) == ["$d", "$e"])
        #expect(kinds("const e = <a><script\nasync src=\"x\"\n></script>it's</a>\nconst s = 1", "tsx").suffix(3).map(\.0) == ["a", "const", "1"])
        // Attributes on lines of their own, also with the names of statements
        let tag = kinds("const e = <Panel\n  class=\"a\"\n  for='b'\n  // it's a note\n  disabled\n  {...x}\n  if={c}>it's</Panel>\nconst s = 1", "tsx")
        #expect(tag.filter { $0.1 == .builtin }.map(\.0) == ["class", "for", "disabled", "if"])
        #expect(tag.contains { $0 == ("// it's a note", .comment) })
        #expect(tag.suffix(2).map(\.0) == ["const", "1"])
    }

    /// The closing tag of one element is not that of another, or of the parameter of a generic function
    @Test func aClosingTagClosesOneElement() {
        for start in ["type F = <T>(x: T) => T\nconst e = <T>it's</T>", "const f = <T>(x: T): T => x\nconst e = <T>it's</T>", "const e = <ul><li>it's<li>it's</li></ul>",
                      "const e = <T>(it's)</T>"] {
            #expect(kinds(start + "\nconst s = 'it'", "tsx").suffix(3).map(\.0) == [start.hasSuffix("ul>") ? "ul" : "T", "const", "'it'"], "\(start)")
        }
        #expect(kinds("type F = <T>(x: T) => T\nconst a = 'x'\nconst e = <T>it's</T>", "tsx").contains { $0 == ("'x'", .string) })
    }

    /// Whether a slash divides or begins a regular expression depends on what is before it
    @Test func aSlashIsReadByWhatIsBeforeIt() {
        let strings = [("a++ / 2 / 'q'", ["'q'"]), ("a-- / 2 / 'q'", ["'q'"]), ("let a = b! / 2; let c = 'x' / 3", ["'x'"]), ("(a) / 2 / 'q'", ["'q'"]),
                       ("a.return / 2 / 'q'", ["'q'"]), ("a[0] / 2 / 'q'", ["'q'"]), ("if (x) /re'/.test(y); 'q'", ["/re'/", "'q'"]),
                       ("while (f(x)) /'/.test(y); 'q'", ["/'/", "'q'"]), ("return /'/g", ["/'/g"]), ("a = !/'/.test(b)", ["/'/"]), ("a = b != /'/", ["/'/"]),
                       ("const r = /[/*]/.test(p); 'q'", ["/[/*]/", "'q'"])]
        for (code, wanted) in strings {
            for ext in ["ts", "tsx", "js"] { #expect(kinds(code, ext).filter { $0.1 == .string }.map(\.0) == wanted, "\(code) \(ext)") }
        }
        let svelte = kinds("{ok && /[/*]/.test(path)}<p>it's</p>", "svelte")
        #expect(svelte.contains { $0 == ("p", .keyword) })
        #expect(!svelte.contains { $0.1 == .comment })
    }

    @Test func aSlashIsReadByWhatIsBeforeItAlsoFurtherAway() {
        #expect(kinds("if /* note */ (x) /re'/.test(y)", "js").contains { $0 == ("/re'/", .string) })
        #expect(kinds("if (ok) {}\n/'/.test(a)", "js").contains { $0 == ("/'/", .string) })
        // Words that are names as well
        for name in ["get", "set", "from", "as", "type", "async"] {
            #expect(!kinds("const x = \(name) / 2 / 3", "ts").contains { $0.1 == .string }, "\(name)")
        }
        #expect(kinds("return /'/", "js").contains { $0 == ("/'/", .string) })
    }

    @Test func aTemplateEndsWithItsOwnQuote() {
        for code in ["`a${b}c`", "`a${`b${`c`}`}`", "`${f(/`/, '`', \"}\")}`", "`${{ a: 1 }}`", "`\\`${1}\\${`", "`${a /* ` */}`"] {
            #expect(kinds("x = \(code); return 1", "js").map(\.0) == [code, "return", "1"], "\(code)")
        }
        // One without an end does not take the rest
        #expect(kinds("x = `${a`; return 1", "js").map(\.0) == ["`${a`", "return", "1"])
    }

    @Test func severalHeredocsOfOneLineFollowEachOther() {
        #expect(kinds("f(<<A, <<B)\nit's\nA\nreturn 'b'\nB\nreturn 1", "rb").suffix(2).map(\.0) == ["return", "1"])
        #expect(kinds("f(<<~A, <<~B)\n  it's\n  A\n  return 'b'\n  B\nreturn 1", "rb").filter { $0.0 == "return" }.count == 1)
    }

    @Test func aCommentOfRubyEndsWithAWordOfItsOwn() {
        #expect(kinds("=begin\nreturn\n=end!\nreturn\n=end.\nreturn\n=end x\nreturn 1", "rb").map(\.0).suffix(2) == ["return", "1"])
        #expect(kinds("=begin\nreturn\n=end!\nreturn\n=end\nreturn 1", "rb").filter { $0.0 == "return" }.count == 1)
        #expect(kinds("=pod\nreturn\n=cut\nreturn 1", "pl").filter { $0.0 == "return" }.count == 1)
    }

    @Test func theCodeInAPageIsReadAfterABackslash() {
        #expect(kinds(#"<script>const t = "\<?= "hi" ?>"; const u = 1</script>"#, "php").filter { $0.0 == "const" }.count == 2)
        let blade = kinds("@php\n  return 'it';\n@endphp\n@php($a = null)\n<p>it's</p>", "blade.php").map(\.0)
        #expect(blade.contains("return") && blade.contains("null") && blade.suffix(1) == ["p"])
    }

    @Test func aScriptEndsWithItsOwnTag() {
        let word = kinds("<script>const a = `</scripture>`; const b = 1</script><p>it's</p>", "html")
        #expect(word.contains { $0 == ("`</scripture>`", .string) })
        #expect(word.filter { $0.0 == "p" }.count == 2)
        let style = kinds("<style>a { content: '</stylesheet>'; } /* b */</style ><p>", "html")
        #expect(style.contains { $0 == ("/* b */", .comment) })
        // Not with one in the PHP that stands in it
        let php = kinds("<script>const a = <?= json_encode(\"</script>\") ?>; const next = 1;</script><p>it's</p>", "php")
        #expect(php.filter { $0.0 == "const" }.count == 2)
        #expect(php.contains { $0 == ("1", .number) })
        #expect(php.filter { $0.0 == "p" }.count == 2)
        // PHP in the quotes of a script has quotes of its own
        let quoted = kinds("<script>const a = '<?= $x['a'] ?>!'; const b = 1</script>", "php")
        #expect(quoted.filter { $0.0 == "const" }.count == 2)
        #expect(quoted.filter { $0.1 == .string }.map(\.0) == ["'", "'a'", "!'"])
    }

    // MARK: - Servers and settings

    @Test func directivesAreToldByWhereTheyStand() {
        let nginx = kinds("""
        # it's
        http { server { listen 443 ssl; server_name example.com
              www.example.com; # note
          location ~* \\.(jpg|png)$ { add_header X-A "it's $host"; proxy_set_header Host ${host}; } } }
        """, in: .named("nginx"))
        #expect(nginx.filter { $0.1 == .keyword }.map(\.0) == ["http", "server", "listen", "server_name", "location", "add_header", "proxy_set_header"])
        #expect(nginx.contains { $0 == ("${host}", .builtin) })
        #expect(nginx.contains { $0 == ("443", .number) })
        #expect(nginx.contains { $0 == ("# note", .comment) })

        let apache = kinds("""
        <IfModule mod_rewrite.c>
          RewriteEngine On
          RewriteCond %{REQUEST_FILENAME} !-f
          RewriteRule ^(.*)$ index.php?x=$1#a [L]
        </IfModule>
        """, in: Language.detect(URL(fileURLWithPath: ".htaccess")))
        #expect(apache.filter { $0.1 == .keyword }.map(\.0) == ["IfModule", "RewriteEngine", "RewriteCond", "RewriteRule", "IfModule"])
        #expect(apache.filter { $0.1 == .builtin }.map(\.0) == ["On", "%{REQUEST_FILENAME}", "$1"])
        #expect(!apache.contains { $0.1 == .comment })

        let ini = kinds("; it's\n[a.b]\nkey.one = John's #1\nother words here", "ini")
        #expect(ini.map(\.0) == ["; it's", "[a.b]", "key.one", "1"])
    }

    @Test func aServersFilesAreToldByTheirFolder() {
        func name(_ path: String) -> String { Language.detect(URL(fileURLWithPath: path)).name }
        #expect(name("/p/nginx.conf") == "nginx")
        #expect(name("/p/docker/nginx/conf.d/default.conf") == "nginx")
        #expect(name("/p/nginx/templates/default.conf.template") == "nginx")
        #expect(name("/etc/nginx/sites-available/example.com") == "nginx")
        #expect(name("/etc/apache2/sites-available/example.conf") == "Apache")
        #expect(name("/p/httpd.conf") == "Apache")
        #expect(name("/p/redis.conf") == "Config")
        #expect(name("/p/nginx/index.html") == "HTML")
        // The folder has to be called that, and other programs keep their files in it as well
        for path in ["/my-nginx-site/config/server.conf", "/apache-kafka/server.conf", "/p/nginx/supervisord.conf", "/p/nginx/redis.conf", "/p/apache-kafka.conf"] {
            #expect(name(path) == "Config", "\(path)")
        }
        #expect(name("/p/my-nginx.conf") == "nginx")
        #expect(name("/p/conf/httpd-vhosts.conf") == "Apache")
        #expect(name("/p/nginx/Dockerfile") == "Dockerfile")
        #expect(name("/nginx/a/b/c/d/some.conf") == "Config")
    }

    // MARK: - The table

    @Test func theMajorLanguagesAreKnown() {
        let files = [
            "a.php": "PHP", "a.phtml": "PHP", "artisan": "PHP", "a.jsx": "JSX", "a.tsx": "TSX", "a.cs": "C#", "a.fs": "F#", "a.vb": "Visual Basic",
            "a.scala": "Scala", "a.dart": "Dart", "a.lua": "Lua", "a.pl": "Perl", "a.R": "R", "a.jl": "Julia", "a.ex": "Elixir", "a.erl": "Erlang",
            "a.hs": "Haskell", "a.ml": "OCaml", "a.clj": "Clojure", "a.el": "Lisp", "a.zig": "Zig", "a.nim": "Nim", "a.f90": "Fortran", "a.pas": "Pascal",
            "a.sol": "Solidity", "a.asm": "Assembly", "a.groovy": "Groovy", "build.gradle": "Groovy", "Jenkinsfile": "Groovy", "a.ps1": "PowerShell",
            "a.bat": "Batch", "a.vue": "Vue", "a.svelte": "Svelte", "a.astro": "Astro", "a.erb": "ERB", "a.twig": "Twig", "a.hbs": "Handlebars",
            "a.xml": "XML", "a.svg": "XML", "a.graphql": "GraphQL", "a.proto": "Protocol Buffers", "a.ini": "INI", ".env.local": "Environment",
            "CMakeLists.txt": "CMake", "Dockerfile.dev": "Dockerfile", "a.tex": "LaTeX", "a.jsp": "JSP", "a.cshtml": "Razor", "a.heex": "EEx", ".gitconfig": "Config", "a.nix": "Nix", "a.feature": "Gherkin", "phpunit.xml.dist": "XML",
        ]
        for (file, name) in files { #expect(Language.detect(URL(fileURLWithPath: file)).name == name, "\(file)") }
        // A variant of a file is what the file is, whatever its ending means elsewhere. A paper about it is not.
        // But the scripts that make one, or stand in for one, are what they are written in.
        for (file, name) in ["Makefile.inc": "Makefile", "Makefile.am": "Makefile", "Dockerfile.php": "Dockerfile", ".env.staging": "Environment", "Dockerfile.md": "Markdown",
                             "Makefile.PL": "Perl", "Makefile.PL.example": "Perl", ".env.local.php.example": "PHP", "Dockerfile.md.example": "Markdown", ".env.example": "Environment", "Makefile.PL.example.bak": "Perl", "nginx.conf.template.bak": "nginx", "Dockerfile.dev.sample": "Dockerfile", "Makefile.py": "Python", ".env.local.php": "PHP", ".env.ts": "TypeScript"] {
            #expect(Language.detect(URL(fileURLWithPath: file)).name == name, "\(file)")
        }
        #expect(kinds("x if defined?(y) and nil", "rb").map(\.0) == ["if", "defined?", "and", "nil"])
        // The sign ends a word, and does not begin the next
        #expect(kinds("if !File.exist?(p) || !self.ok? || !nil", "rb").map(\.0) == ["if", "File", "exist?", "self", "nil"])
        #expect(kinds("a!=nil && save!(b)", "rb").map(\.0) == ["nil", "save!"])
        #expect(kinds("if !true, do: File.exists?(p)", "ex").map(\.0) == ["if", "true", "do", "File", "exists?"])
    }

    /// Two languages must not claim the same file, and one that another names has to be there
    @Test func theTableContradictsItselfNowhere() {
        for language in Language.all {
            #expect(Set(Language.words(language.keywords)).isDisjoint(with: Language.words(language.builtins)), "\(language.name)")
        }
        for claims in [Language.all.flatMap { Language.words($0.extensions) }, Language.all.flatMap { Language.words($0.fileNames) }, Language.all.map(\.name)] {
            #expect(Dictionary(grouping: claims) { $0 }.filter { $1.count > 1 }.keys.sorted() == [])
        }
        #expect(Language.all.allSatisfy { $0.extensions == $0.extensions.lowercased() })
        for language in Language.all {
            if language.caseInsensitive { #expect((language.keywords + language.builtins).allSatisfy { !$0.isUppercase }, "\(language.name)") }
            guard let markup = language.markup else { continue }
            for name in markup.islands.compactMap(\.language) + [markup.braces, markup.frontMatter, markup.directives].compactMap({ $0 }) {
                #expect(Language.named(name).name == name, "\(language.name)")
            }
        }
    }

    @Test func aCharacterIsTheOnlyThingInItsQuotes() {
        #expect(kinds("fn f<'a>(x: &'a str) { let q = '\"'; let n = '\\n'; } // note", "rs").map(\.0).suffix(3) == ["let", "'\\n'", "// note"])
        #expect(kinds("let x' = '\"' -- note", "hs").map(\.0) == ["let", "'\"'", "-- note"])
    }

    @Test func eachLanguageHasItsOwnComments() {
        let comments = [("lua", "--[[ it's\n]]"), ("ps1", "<# it's\n#>"), ("hs", "{- it's\n-}"), ("ml", "(* it's\n*)"), ("jl", "#= it's\n=#"),
                        ("nim", "#[ it's\n]#"), ("clj", "; it's"), ("erl", "% it's"), ("vb", "' it's"), ("bat", "REM it's"), ("f90", "! it's"),
                        ("rb", "=begin\nit's\n=end"), ("twig", "{# it's #}"), ("erb", "<%# it's %>"), ("adb", "-- it's"), ("pas", "{ it's }")]
        for (ext, comment) in comments { #expect(kinds("x\n" + comment, ext).last.map { $0 == (comment, .comment) } ?? false, "\(ext)") }
        // =end counts at the start of a line and as a word of its own, and takes the rest of its line
        #expect(kinds("=begin\nfoo=end\n=ending\n  =end\n=end it's\nif x", "rb").map(\.0) == ["=begin\nfoo=end\n=ending\n  =end\n=end it's", "if"])
        #expect(kinds("=head1 it's\n\n=cut\nif (1)", "pl").first! == ("=head1 it's\n\n=cut", .comment))
        // A number of ARM's is none, whatever begins a comment elsewhere
        let arm = kinds("# note\n  sub sp, sp, #32 // a\n  mov x0, #-1 ; b\n  ret # c", "s")
        #expect(arm.filter { $0.1 == .comment }.map(\.0) == ["# note", "// a", "; b", "# c"])
        #expect(arm.contains { $0 == ("32", .number) })
        // Times as a function, a value and a percent sign are none
        #expect(!kinds("let f = (*)", "fs").contains { $0.1 == .comment })
        #expect(!kinds("50\\% of", "tex").contains { $0.1 == .comment })
        #expect(!kinds("REMOVE x", "bat").contains { $0.1 == .comment })
        #expect(kinds("#!/usr/bin/env node\nlet a", "js").first! == ("#!/usr/bin/env node", .comment))
        #expect(!kinds("#![allow(x)]", "rs").contains { $0.1 == .comment })
    }

    /// Wherever the text ends or begins, in every language: the tokens stay in the text and in order. The editor hands
    /// them to the text view as they are.
    @Test func theTokensAreInOrderWhereverTheTextEnds() {
        // Short ones, so that every place can be tried
        let texts = ["<?php $a = <<<X\n ${a} X\nX; ?><b>", "<script lang=\"ts\">a = `x ${b}`</script>{#if 'a'}", "= <b c={d} e='f'>{g}<h/></b>\nconst i = <J\nk()",
                     "@if (a(')')) <!-- c --> <a b='<?= 1 ?>' {...c}>", "/[/]/g \"\\\" '\\'' \"\"\"é😀\"\"\" 'x' '\\n'", "(* *) [[ ]] {- -} #= =# @\" \"@ %{A} --[[",
                     "a = <<~Y\n Y\n<<Z\nZ\n=begin\n=end x", "<%# %> <%= 1 %> {{ b }} {% x %} ---\na: 'b",
                     "<script>`${1 /* <?= \"*/}`7\n\" ?> */}`"]
        for language in Language.all {
            for text in texts {
                let units = Array(text.utf16)
                for cut in 0...units.count {
                    for part in [units[..<cut], units[cut...]] {
                        // As the lexer sees it: half of a surrogate pair is replaced by one unit
                        let part = String(decoding: part, as: UTF16.self)
                        var last = 0
                        for token in Lexer.tokenize(part, language: language) {
                            guard token.location >= last, token.length > 0 else { Issue.record("\(language.name): \(part)"); return }
                            last = token.location + token.length
                        }
                        #expect(last <= part.utf16.count, "\(language.name): \(part)")
                    }
                }
            }
        }
    }

    /// The time grows with the length and no faster, also for a text made to be slow: four times as much takes about four
    /// times as long, and not sixteen. Counted is the time the thread works, not the time that passes: on a busy Mac that
    /// says nothing.
    @Test func aTextMadeToBeSlowIsNot() {
        func time(_ code: String, _ ext: String) -> Double {
            // The least of three: what else the processor does only adds to it
            (0..<3).map { _ in
                let before = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                _ = kinds(code, ext)
                return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - before) / 1e6
            }.min()!
        }
        // Closing tags with a long name first, then many others: a table that grows would hash the long one again and again
        func names(_ count: Int) -> String { "</" + String(repeating: "a", count: count * 4) + ">" + (0..<count).map { "</b\($0)>" }.joined() + "= <c>" }
        let pieces = [("<a ", "tsx"), ("<a>", "tsx"), ("= <a>{", "jsx"), ("= <a b={", "tsx"), ("= <a\n;", "tsx"), ("= <T>(", "tsx"), ("=/[", "js"), ("<script>", "html"),
                      ("<script><?= ", "php"), ("{{", "vue"), ("@a(", "blade.php"), ("<?= ", "php"), ("<?php $a = <<<A\n", "php"), ("x <<A\n", "rb"),
                      ("\n=begin", "rb"), ("`${", "js"), ("`${`", "js"), ("`${}`", "js"), ("{", "svelte"), ("<b c='", "html"), ("'", "rs"), ("= < ", "tsx")]
        for (piece, ext) in pieces {
            let few = time(String(repeating: piece, count: 2_000), ext), many = time(String(repeating: piece, count: 8_000), ext)
            #expect(many < 9 * few + 20, "\(piece) \(ext): \(few) ms, \(many) ms")
        }
        let few = time(names(2_000), "tsx"), many = time(names(8_000), "tsx")
        #expect(many < 9 * few + 20, "names: \(few) ms, \(many) ms")
    }

    @Test func unknownExtensionIsPlainText() {
        #expect(Language.detect(URL(fileURLWithPath: "a.unknownext")).name == "Plain Text")
        #expect(Language.detect(URL(fileURLWithPath: "/p/Makefile")).name == "Makefile")
    }
}
