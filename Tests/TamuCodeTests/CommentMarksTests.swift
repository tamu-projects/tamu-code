import AppKit
import Testing
import TamuCore
@testable import TamuCode

/// Which marks make lines a comment, by where in the file they are
@Suite struct CommentMarksTests {
    /// The marks for the lines from the one that has `first` to the one that has `last`
    private func marks(_ text: String, _ file: String, _ first: String, _ last: String? = nil) -> String {
        let all = text as NSString
        let start = all.lineRange(for: all.range(of: first)).location
        // Without the last line break, as the editor asks
        var end = NSMaxRange(all.lineRange(for: all.range(of: last ?? first)))
        if end > start, all.character(at: end - 1) == 10 { end -= 1 }
        let found = Language.detect(URL(fileURLWithPath: file)).commentMarks(for: NSRange(location: start, length: end - start), in: text)
        return found.map { $0.line ?? $0.open ?? "-" } ?? "none"
    }

    @Test func aPageWithPHPHasTwoKindsOfComment() {
        let page = """
        <p>text</p>
        <?php
        $a = 1;
          $b = 2;
        ?>
        <?php echo $a; ?>
        <b><?= $b ?></b>
        <script>
        let c = 1;
        let d = <?= $d ?>;
        </script>
        <i>end</i>
        """
        for file in ["a.php", "a.phtml", "a.inc"] {
            #expect(marks(page, file, "text") == "<!--")
            #expect(marks(page, file, "$a = 1") == "//")
            #expect(marks(page, file, "$a = 1", "$b = 2") == "//")
            #expect(marks(page, file, "let c") == "//")
            // No comment of the page stops these
            for (first, last) in [("<?php", "<?php"), ("echo", "echo"), ("<b>", "<b>"), ("text", "$a = 1"), ("$b = 2", "echo"), ("text", "end"), ("let d", "let d"), ("?>", "?>")] {
                #expect(marks(page, file, first, last) == "none", "\(first) \(last)")
            }
        }
        // It runs in a comment of the page as well
        for (open, close) in [("<!--", "-->"), ("<![CDATA[", "]]>")] {
            let hidden = "\(open)\n<?php\n$a = 1;\n?>\n<?php echo $v; ?>\n\(close)\n"
            #expect(marks(hidden, "a.php", "$a") == "//")
            #expect(marks(hidden, "a.php", "echo") == "none")
        }
        #expect(marks("<!--\n<%= b %>\n-->\n", "a.erb", "<%=") == "none")
        // A `//` ends with the PHP, and so does the string it would have in it: the other comment does not
        #expect(marks("<?php\necho '<?xml version=\"1.0\"?>';\n", "a.php", "echo") == "/*")
        #expect(marks("<?php\necho '?>*/';\n", "a.php", "echo") == "none")
        // A file that is PHP to its end
        #expect(marks("<?php\n$a = 1;\n", "a.php", "$a") == "//")
    }

    @Test func theTemplatesWhoseCommentsHideTheirCodeAreCommentedWithThem() {
        for (file, line, mark) in [("a.blade.php", "@if ($a) {{ $b }}", "{{--"), ("a.twig", "{% if a %}{{ b }}", "{#"), ("a.liquid", "{{ b }}", "{% comment %}"),
                                   ("a.hbs", "{{ b }}", "{{!--"), ("a.jsp", "<%= b %>", "<%--"), ("a.heex", "<%= b %>", "<%!--"), ("a.cshtml", "@if (a)", "@*"),
                                   ("a.vue", "<p>{{ b }}</p>", "<!--"), ("a.svelte", "{#if a}{b}{/if}", "<!--"), ("a.xml", "<a/>", "<!--")] {
            #expect(marks("<p>\n\(line)\n</p>", file, line) == mark, "\(file)")
        }
        // Also in a script and a style, where the code of the template runs all the same
        for (file, line, mark) in [("a.blade.php", "let d = {{ $d }};", "{{--"), ("a.blade.php", "@if ($a)", "{{--"), ("a.jsp", "let d = ${d};", "<%--"),
                                   ("a.twig", "let d = {{ d }};", "{#"), ("a.heex", "let d = <%= d %>;", "<%!--")] {
            for tag in ["script", "style"] { #expect(marks("<\(tag)>\n\(line)\n</\(tag)>", file, line) == mark, "\(file) \(tag)") }
        }
        // Theirs end at the first mark inside, or do not stop the code
        for (file, line) in [("a.erb", "<%= b %>"), ("a.ejs", "<%= b %>"), ("a.mustache", "{{ b }}")] {
            #expect(marks("<p>\n\(line)\n</p>", file, line) == "none", "\(file)")
            #expect(marks("<p>\n\(line)\n</p>", file, "</p>") != "none", "\(file)")
        }
    }

    @Test func aScriptAndAStyleHaveTheCommentOfTheirLanguage() {
        let page = "<template>\n<p>a</p>\n</template>\n<script>\nlet a = 1\n</script>\n<style>\n.b { }\n</style>\n<style lang=\"scss\">\n.c { }\n</style>\n"
        #expect(marks(page, "a.vue", "<p>") == "<!--")
        #expect(marks(page, "a.vue", "let a") == "//")
        #expect(marks(page, "a.vue", ".b") == "/*")
        #expect(marks(page, "a.vue", ".c") == "//")
        // The whole of a script, but not a part of it with something else
        #expect(marks(page, "a.vue", "<script>", "</script>") == "<!--")
        #expect(marks(page, "a.vue", "let a", ".b") == "none")
        // A line without text gets no comment of another language
        for (text, file) in [("<script>\nlet a\n\nlet b\n</script>", "a.vue"), ("<%\na\n\nb\n%>", "a.erb")] {
            let line = (text as NSString).range(of: "\n\n").location + 1
            let found = Language.detect(URL(fileURLWithPath: file)).commentMarks(for: NSRange(location: line, length: 0), in: text)
            #expect(found?.line != nil, "\(file)")
        }
    }

    @Test func theTextOfAnElementHasItsOwnComment() {
        let code = """
        const a = 1
        return (
          <div
            title="b"
          >
            text c
            <Row d={1} />
            {items.map((e) => {
              return f(e)
            })}
          </div>
        )
        """
        for file in ["a.tsx", "a.jsx", "a.js"] {
            for line in ["const a", "title", "return f"] { #expect(marks(code, file, line) == "//", "\(line)") }
            for line in ["text c", "<Row"] { #expect(marks(code, file, line) == "{/*", "\(line)") }
            // The text with the end of its element, and code with a part of an element
            #expect(marks(code, file, "text c", "</div>") == "none")
            #expect(marks(code, file, "const a", "text c") == "none")
            #expect(marks(code, file, "const a", "</div>") == "//")
        }
        // Names that begin with a dollar sign, and an attribute that is also a word of the language
        #expect(marks("const e = (\n<div>\n<Row $d=\"x\">in</Row>\ntext2\n</div>\n)", "a.tsx", "text2") == "{/*")
        #expect(marks("const e = (\n<Head>\n<script\nasync src=\"x\"\n></script>\n<Meta />\n</Head>\n)", "a.tsx", "<Meta") == "{/*")
        // A line of a text that begins with a word of the language is still text, and code is none
        for text in ["import duties {calculate()}", "let {name} go", "class action", "function of {x}", "export goods"] {
            #expect(marks("const e = <p>\n\(text)\n</p>\n", "a.tsx", text) == "{/*", "\(text)")
        }
        for text in ["export class rosters to CSV.", "export default settings", "import Foo from 'foo'", "const a = 1", "<Row a='b'>it's</Row>"] {
            let code = "const e = (\n  <div>\n    <h1>t</h1>\n    <p>\n      \(text)\n    </p>\n  </div>\n)\n"
            for line in ["<h1>", text] { #expect(marks(code, "a.tsx", line) == "{/*", "\(text)") }
            #expect(marks("const e = <pre>\n\(text)\n</pre>\n", "a.jsx", text) == "{/*", "\(text)")
            #expect(marks("const e = <a\n  b=\"c\n    \(text)\n  \"\n/>\nf()", "a.tsx", text) == "none")
        }
    }

    @Test func aFileOfOneLanguageHasOneComment() {
        for (file, mark) in [("a.bat", "REM"), ("a.swift", "//"), ("a.css", "/*"), ("a.ini", ";"), ("nginx.conf", "#"), ("a.s", "/*"), ("Makefile.PL", "#"), (".env.local.php", "<!--"), ("a.asm", ";"), ("a.re", "//"),
                             ("a.ml", "(*"), ("a.bib", "none")] {
            #expect(marks("one\ntwo\n", file, "two") == mark, "\(file)")
        }
    }

    /// Whatever the script takes it for: PHP runs before anybody reads the page
    @Test func aScriptWithPHPInItIsLeftAlone() {
        let lines = ["/* <?php f(); ?> */", "let a = 1 // <?= g() ?>", "let r = /<?= $r ?>/", "let t = `<?= $t ?>`", #"let u = "\<?= "hi" ?>";"#, "let v = <?PHP echo 1 ?>"]
        for line in lines {
            for tag in ["script", "style"] { #expect(marks("<\(tag)>\n\(line)\n</\(tag)>\n", "a.php", line) == "none", "\(line)") }
        }
        for line in ["/* <%= f %> */", "let a = 1 // <%= g %>"] {
            for file in ["a.erb", "a.ejs"] { #expect(marks("<script>\n\(line)\n</script>\n", file, line) == "none", "\(file) \(line)") }
        }
        // PHP and Smarty also run in files that are called HTML
        for line in ["<p><?= 1 ?></p>", "<?php f() ?>", "<p>{$user.name}</p>", "{if $a}", "{include file='x'}", "{{ a }}", "let a = {$b};"] { #expect(marks("<i>\n\(line)\n</i>", "a.tpl", line) == "none", "\(line)") }
        #expect(marks("<?php\n$a = 1;\n?>\n<p>\n", "a.html", "$a") == "none")
        #expect(marks("<?php\n$a = 1;\n?>\n<p>\n", "a.html", "<p>") == "<!--")
        for line in ["if (a) {$('b').c()}", "if (a) {$el.hide();}", "const {$t} = i18n();", "const id = `#${$el.attr('id')}`;"] {
            #expect(marks("<script>\n\(line)\n</script>", "a.html", line) == "//", "\(line)")
        }
        // The end alone, without a beginning, is a text
        #expect(marks("<i>\n<p>a ?> b</p>\n", "a.html", "<p>") == "<!--")
    }

    /// In the middle of a string, a tag or a comment a mark is a part of that, or ends it
    @Test func whereNoCommentCanBeginNoneIsMade() {
        let php = "<?php\n$s = \"a\nb\"; f();\n$t = <<<X\n<p>\nX;\ng();\n"
        for (first, last) in [("b\"", "b\""), ("$s", "$s"), ("<p>", "<p>"), ("X;", "X;"), ("$t", "<p>")] { #expect(marks(php, "a.php", first, last) == "none", "\(first)") }
        for (first, last) in [("$s", "f()"), ("$t", "X;"), ("g()", "g()")] { #expect(marks(php, "a.php", first, last) == "//", "\(first)") }
        let script = "const a = `x\n${f()}\n`\nconst b = <i c=\"d\n  e\">f</i>\n"
        for line in ["${f()}", "  e\""] { #expect(marks(script, "a.js", line) == "none", "\(line)") }
        #expect(marks(script, "a.js", "const a", "`\nconst b") == "none")
        #expect(marks("const a = `x\n${f()}\n`\nb()\n", "a.js", "const a", "b()") == "//")
        // One in another, with quotes of all kinds in the code between them
        let nested = "const a = `<ul>${b.map((c) => `\n<li>it's</li>\n`).join('`}')}</ul>`\nlet d = `'${e.replace(/'/g, `'\\''`)}'`;\nf()\n"
        for (line, mark) in [("<li>", "none"), ("let d", "//"), ("f()", "//")] {
            #expect(marks(nested, "a.js", line) == mark, "\(line)")
            #expect(marks("<script>\n\(nested)</script>", "a.html", line) == mark, "\(line)")
        }
        #expect(marks("<style>\n/*\n.a {}\n.b {}\n*/\n.c {}\n</style>", "a.html", ".a") == "none")
        #expect(marks("<style>\n/*\n.a {}\n.b {}\n*/\n.c {}\n</style>", "a.vue", ".c") == "/*")
        let page = "<a\n  :b=\"c\"\n  d=\"e\n  f\"\n>\n<!-- g\nh\n-->\n<i>\n"
        for file in ["a.vue", "a.html", "a.xml", "a.php"] {
            for line in ["<a", ":b", "f\"", "h\n"] { #expect(marks(page, file, line) == "none", "\(file) \(line)") }
            #expect(marks(page, file, "<i>") == "<!--")
        }
        // The comment of a template can stand anywhere but in another one of them
        #expect(marks(page, "a.blade.php", ":b") == "{{--")
        #expect(marks("{{-- a\nb\n--}}\n", "a.blade.php", "b") == "none")
        #expect(marks("{{-- a\nb\n--}}\n", "a.blade.php", "a", "--}}") == "{{--")
    }

    /// In every language, and where the lines begin or end one: they are read again with the marks, and have to be comments
    /// then, with all the rest as it was
    @Test func theLinesAreCommentsAfterwardsAndNothingElseChanges() {
        for (file, text, first, last, mark) in [
            // Behind the end of a comment the code runs, and without its beginning it would
            ("a.js", "/* a\n*/ run();\n", "*/", "*/", "none"), ("a.js", "/*\nrun();\n// */\n", "/*\n", "/*\n", "none"), ("a.js", "/*\nrun();\n// */\n", "/*\n", "// */", "//"),
            ("a.php", "<?php\n/* a\n*/ run();\n", "*/", "*/", "none"), ("a.swift", "/* a\n*/ run()\n", "*/", "*/", "none"), ("a.css", "/* a\nb {}\n*/\n", "b", "b", "none"),
            // Heredocs and strings
            ("a.php", "<?php\n$m = <<<T\necho 1;\nT;\n", "$m", "$m", "none"), ("a.php", "<?php\n$m = <<<T\necho 1;\nT;\n", "$m", "T;", "//"),
            ("a.rb", "m = <<~T\n  puts 1\nT\n", "m =", "m =", "none"), ("a.sh", "cat <<T\nrm a\nT\n#e\n", "cat", "#e", "#"),
            ("a.ts", "const s = `a\n${send()}\nb`;\nf()\n", "send", "send", "none"), ("a.ts", "const s = `a\n${send()}\nb`;\nf()\n", "const s", "f()", "//"),
            ("a.py", "\"\"\"a\nb\n\"\"\"\nf()\n", "b\n", "b\n", "none"), ("a.py", "\"\"\"a\nb\n\"\"\"\nf()\n", "f()", "f()", "#"),
            // A comment of the same kind ends the one around it
            ("a.html", "<p>\n<!-- a --> <b>\n", "<p>", "<b>", "none"), ("a.css", "a { }\nb { } /* c */\n", "a", "b", "none"), ("a.css", "a { }\nb { }\n", "a", "b", "/*"),
            ("a.html", "<!-- a --> <i> <!-- b -->\n", "<i>", "<i>", "none"), ("a.html", "<!-- a -->\n", "a", "a", "<!--"),
            ("a.blade.php", "<script>\n/*\n@php\n$a = 1;\n@endphp\n*/\n</script>\n", "$a", "$a", "none"),
            // One script says nothing about the next
            ("a.html", "<script>const u = `abc</script>\n<script>\nconst s = `a\n${run()}\nb`;\nf()\n</script>\n", "run", "run", "none"),
            ("a.html", "<script>const u = `abc</script>\n<script>\nconst s = `a\n${run()}\nb`;\nf()\n</script>\n", "f()", "f()", "//"),
            // An element can be opened and closed by lines of their own
            ("a.tsx", "const e = (\n  <a>\n    <div>\n      it's\n    </div>\n  </a>\n)\n", "<div>", "<div>", "{/*"),
        ] {
            #expect(marks(text, file, first, last) == mark, "\(file): \(first) … \(last)")
        }
    }

    /// What toggling once and twice makes of the lines from `first` to `last`. nil: nothing.
    private func toggled(_ file: String, _ text: String, _ first: String, _ last: String? = nil) -> (once: String?, twice: String?) {
        let language = Language.detect(URL(fileURLWithPath: file))
        func toggle(_ text: String, _ range: NSRange) -> (String, NSRange)? {
            language.commentMarks(for: range, in: text).map { marks in
                let new = marks.toggled((text as NSString).substring(with: range)).text
                return ((text as NSString).replacingCharacters(in: range, with: new), NSRange(location: range.location, length: new.utf16.count))
            }
        }
        let all = text as NSString
        var range = all.lineRange(for: NSUnionRange(all.range(of: first), all.range(of: last ?? first)))
        if all.character(at: NSMaxRange(range) - 1) == 10 { range.length -= 1 }
        let once = toggle(text, range)
        return (once?.0, once.flatMap { toggle($0.0, $0.1)?.0 })
    }

    /// Not every language's strings are read as the language reads them. A quote that was misread takes no line away.
    @Test func aMisreadQuoteDoesNotRefuseTheLinesBehindIt() {
        for (file, text, line, mark) in [
            ("a.go", "x := f(p, `\\`, `/`)\na := 1\nb := `c`\n", "a := 1", "//"), ("a.md", "Use `\\` here\n\nText\n\n`a`\n", "Text", "<!--"),
            ("a.ex", "x = ?\"\na = 1\nb = \"c\"\n", "a = 1", "#"), ("a.clj", "(f \\\")\n(a 1)\n(b \"c\")\n", "(a 1)", ";"), ("a.rs", "let p = r\"C:\\\";\nlet a = 1;\nlet b = \"c\";\n", "let a", "//"),
            ("a.kt", "val p = \"\"\"C:\\\"\"\"\nval a = 1\nval b = \"\"\"c\"\"\"\n", "val a", "//"),
        ] {
            #expect(marks(text, file, line) == mark, "\(file)")
            let both = toggled(file, text, line)
            #expect(both.once != text && both.twice == text, "\(file)")
        }
    }

    /// Only a comment is taken away, whatever a line begins with, and twice gives the text back
    @Test func toggledTwiceTheTextIsWhatItWas() {
        for (file, text, line) in [
            ("a.rb", "a = <<~T\n  #{b}\n  #include <c>\nT\n", "#{b}"), ("a.py", "a = \"\"\"\n# b\n\"\"\"\n", "# b"), ("a.js", "a = `\n// b\n`\n", "// b"), ("a.ps1", "<#\na\n#>\nb\n", "#>"),
            ("a.lua", "--[[\na\n]]\n", "--[["), ("a.jl", "#=\na\n=#\n", "#="), ("a.nim", "#[\na\n]#\n", "#["),
        ] {
            // These begin like a comment and are none, or begin one that goes on
            #expect(toggled(file, text, line).once == nil, "\(file)")
        }
        for (file, text, line, once) in [
            ("a.lua", "--[[ a ]]\nb\n", "--[[", "-- --[[ a ]]\nb\n"), ("a.swift", "/// a\nb\n", "///", "// /// a\nb\n"), ("a.rs", "//! a\nb\n", "//!", "// //! a\nb\n"),
            ("a.sh", "#!/bin/sh\nb\n", "#!", "# #!/bin/sh\nb\n"), ("a.lisp", ";; a\n(b)\n", "(b)", ";; a\n; (b)\n"), ("a.html", "<!-- a -->  \nb\n", "a", "a  \nb\n"),
            ("a.html", "\u{3000}<b>\n", "<b>", "<!-- \u{3000}<b> -->\n"), ("a.ml", "let a = 1 (* b *)\nlet c = 2\n", "let a", "(* let a = 1 (* b *) *)\nlet c = 2\n"),
            ("a.go", "// a\nb\n", "// a", "a\nb\n"), ("a.go", "//a\nb\n", "//a", "a\nb\n"),
            ("a.tsx", "const a = (\n<Rs>\n<R\npath=\"/\"\nelement={\n<Home />\n}\n/>\n</Rs>\n)\n", "element={", "const a = (\n<Rs>\n<R\npath=\"/\"\n// element={\n<Home />\n}\n/>\n</Rs>\n)\n"),
        ] {
            let both = toggled(file, text, line)
            #expect(both.once == once, "\(file) \(line)")
            // What was a comment before is one again, with the space this app writes
            #expect(both.twice == text || ["a.html", "a.go"].contains(file), "\(file) \(line)")
        }
    }

    /// Taking marks away can bring something back that goes on over the lines
    @Test func aCommentThatHidesTheBeginningOfAnotherStays() {
        for (file, text, first) in [("a.js", "// /*\nrun();\n// */\n", "// /*"), ("a.swift", "// /*\nrun()\n// */\n", "// /*"), ("a.js", "// a = `\nrun();\nb = `c`;\n", "// a"),
                                    ("a.py", "# \"\"\"\nrun()\n\"\"\"a\"\"\"\n", "# \"\"\""), ("a.php", "<?php\n// $a = <<<T\nrun();\nT;\n", "// $a"), ("a.html", "<!-- <style> -->\na { b: \"c\" }\n<!-- </style> -->\n", "<!-- <s")] {
            #expect(toggled(file, text, first).once == nil, "\(file)")
        }
        // The next line is a part of the comment in C
        #expect(toggled("a.c", "// f(); \\\ng();\n", "// f").once == nil)
        #expect(toggled("a.c", "// f(); \\\ng();\nh();\n", "// f", "g()").once != nil)
        // The lines of an element come back one by one, too
        #expect(toggled("a.jsx", "// const e = <div>\n// run()\n// </div>\n", "// const", "// </div>").once == "const e = <div>\nrun()\n</div>\n")
        #expect(toggled("a.jsx", "const e = <a>\n  {/* <b> */}\n  c\n  {/* </b> */}\n</a>\n", "<b>").once == "const e = <a>\n  <b>\n  c\n  {/* </b> */}\n</a>\n")
        #expect(toggled("a.js", "// /*\n// run();\n// */\n", "// /*", "// */").once == "/*\nrun();\n*/\n")
        #expect(toggled("a.js", "// run()\nb()\n", "// run").once == "run()\nb()\n")
        #expect(toggled("a.html", "<!-- <p>\n<b> -->\n", "<!--", "-->").once == "<p>\n<b>\n")
        #expect(toggled("a.css", "/* a */ \t\nb {}\n", "/* a").once == "a \t\nb {}\n")
    }

    /// Some languages count the marks: a comment in a comment does not end the one around it
    @Test func aCommentInACommentEndsOnlyItself() {
        for file in ["a.swift", "a.kt", "a.rs", "a.scala", "a.dart"] {
            let text = "/* a\n  /* b */\n*/ run()\nf()\n"
            #expect(marks(text, file, "*/ run") == "none" && marks(text, file, "/* b") == "none" && marks(text, file, "f()") == "//", "\(file)")
        }
        #expect(marks("/* a\n/* b */\nf()\n", "a.java", "f()") == "//")
        #expect(marks("let a = (* b *) 1\nlet c = (* d\n", "a.ml", "let a") == "(*")
    }

    /// Whatever is behind the lines, only marks are ever taken away
    @Test func nothingButTheMarksIsTakenAway() {
        for (text, line, once) in [("  end\n(* a longer comment *)\n", "end", "  (* end *)\n(* a longer comment *)\n"), ("  a b;\nprint \"hello world long\"\n", "a b", "  (* a b; *)\nprint \"hello world long\"\n"),
                                   ("(* a (* b *) *)\nc\n", "(* a", "a (* b *)\nc\n"), ("(* a *) b (* c *)\nd\n", "(* a", "(* (* a *) b (* c *) *)\nd\n")] {
            let both = toggled("a.ml", text, line)
            #expect(both.once == once && both.twice == text, "\(line)")
        }
        #expect(toggled("a.ml", "(* a (* b\nc\n", "(* a").once == nil)
        // Also when it is said to be a comment and is none
        var marks = CommentMarks(block: ("(*", "*)"))
        marks.isOn = true
        for text in ["end", "(* a", "a *)", "(*)", ""] { #expect(marks.toggled(text).text == text) }
        marks = CommentMarks(line: "//")
        marks.isOn = true
        #expect(marks.toggled("a\n// b").text == "a\nb")
    }

    /// What a comment says of the marks does not count where the language does not count it
    @Test func theMarksInACommentAreCountedAsTheLanguageDoes() {
        for (file, text) in [("a.purs", "{- a {- b -}\nf 1\n"), ("a.fs", "(* the (*) of *)\nf 1\n"), ("a.ml", "(* only \"(*\" *)\nf 1\n"), ("a.ml", "(* a = '\"' *)\nf 1\n"), ("a.ml", "(* a = '\\\"' or b' *)\nf 1\n"), ("a.hs", "{- a {- b -} -}\nf 1\n")] {
            #expect(marks(text, file, "f 1") != "none", "\(file)")
        }
        #expect(marks("{- a {- b -}\nf 1\n", "a.hs", "f 1") == "none")
    }

    @Test func whatRubyPutsIntoAStringIsNoComment() {
        for file in ["a.rb", "a.ex", "a.cr"] { #expect(marks("s = \"a\n#{run()}\nb\"\n", file, "#{") == "none", "\(file)") }
        #expect(marks("#{ a }\nb\n", "a.sh", "#{") == "#")
        let text = "s = \"a\n# b\n#{run()}\n# c\nd\"\n"
        for (first, last) in [("# b", "#{"), ("#{", "# c"), ("# b", "# c")] { #expect(toggled("a.rb", text, first, last).once == nil, "\(first)") }
        #expect(marks("s = \"\"\"\n  \n#{run()}\n\"\"\"\n", "a.ex", "  \n#", "#{") == "none")
        // Not so with a sign that code begins with
        #expect(toggled("a.rb", "#@a = 1\nb\n", "#@a").once == "@a = 1\nb\n")
        // All of the string is made a comment, and comes back
        let whole = toggled("a.rb", "s = <<~T\n  #{a}\nT\nb\n", "s =", "\nT")
        #expect(whole.once?.hasPrefix("# s") == true && whole.twice == "s = <<~T\n  #{a}\nT\nb\n")
    }

    /// The lexer took these for something else, and the lines behind them for a part of it
    @Test func theLinesBehindARareSlashOrTypeAreAsUsual() {
        for text in ["if (ok) {} /[/*]/.test(a);\nf()\n", "for await (const x of y) /[/*]/.test(x);\nf()\n", "if (ok) {\n}\n/[/*]/.test(a);\nf()\n"] { #expect(marks(text, "a.js", "f()") == "//", "\(text)") }
        for between in ["/* c */", " // c\n  ", "\n/* c */ // d\n"] {
            let generic = "type F = <T>\(between)(x: T) => T;\n// f()\nconst e = <T>ok</T>\n"
            #expect(toggled("a.tsx", generic, "// f").once == generic.replacingOccurrences(of: "// f", with: "f"), "\(between)")
        }
    }

    /// The parts that are found by their marks alone, when something hides them from the lexer
    @Test func aTagOverLinesIsNotCutByAComment() {
        #expect(marks("<script>\n// @php\n$a = 1;\n@endphp\n</script>\n", "a.blade.php", "$a") == "none")
        #expect(marks("<script>\n// @php\n$a = 1;\n// @php b\n@endphp\n</script>\n", "a.blade.php", "$a") == "none")
        #expect(marks("@php($a = 1)\n<p>\n@php\n$b = 2;\n@endphp\n", "a.blade.php", "<p>") == "{{--")
        #expect(marks("@php $a = 3; @endphp ({{ $a }})\n<p>\n@php\n$b = 2;\n@endphp\n", "a.blade.php", "<p>") == "{{--")
        #expect(marks("{# the {% raw %} tag #}\n<p>\n{% raw %}\n{{ a }}\n{% endraw %}\n", "a.twig", "<p>") == "{#")
        #expect(marks("{# the {% raw %} tag #}\n<p>\n{% raw %}\n{{ a }}\n{% endraw %}\n", "a.twig", "{{ a") == "none")
        for text in ["{assign var=\"a\" value=\"\n  title b\n\"}\n", "{a b='it\\'s'\n  title=c\n}\n"] { #expect(marks(text, "a.tpl", "title") == "none", "\(text)") }
        #expect(marks("{include file=\"{$a}.tpl\"\n  title=$b\n}\n<p>\n", "a.tpl", "title") == "none")
        #expect(marks("{include file=\"{$a}.tpl\"}\n<p>\n", "a.tpl", "<p>") == "<!--")
        #expect(marks("{include file='a'\n  title=$b\n}\n<p>\n", "a.tpl", "title") == "none")
        #expect(marks("{include file='a'\n  title=$b\n}\n<p>\n", "a.tpl", "<p>") == "<!--")
        for (open, line) in [("a {", "  b: c;"), (".a {color: red;", "  b: c;")] { #expect(marks("<style>\n\(open)\n\(line)\n}\n</style>\n", "a.tpl", line) == "/*", "\(open)") }
        #expect(marks("<script>\n$.ajax({url: 'x',\n  a: 1\n})\n</script>\n", "a.tpl", "a: 1") == "//")
    }

    /// The mark must not make a text too long to be read again
    @Test func atTheLimitNothingIsAddedThatCannotBeTakenAway() {
        for (file, head) in [("a.tsx", "f()\n"), ("a.php", "<?php\nf()\n")] {
            for (left, mark) in [(3, "//"), (2, "none"), (0, "none")] {
                let text = head + String(repeating: "a", count: Lexer.limit - head.utf16.count - left)
                #expect(marks(text, file, "f()") == mark, "\(file) \(left)")
            }
        }
        // One in another is only known to be one by reading it
        let nested = "let a = 1 (* b *)\n"
        #expect(marks(nested + String(repeating: "a", count: Lexer.limit - nested.utf16.count - 5), "a.ml", "let a") == "none")
    }

    /// The backslash makes the next line a part of the comment
    @Test func aLineOfAMacroIsLeftAlone() {
        let macro = "#define M(a) do { \\\n    a = b; \\\n} while (0)\nc();\n"
        for file in ["a.c", "a.h", "a.cpp"] {
            #expect(marks(macro, file, "a = b") == "none")
            #expect(marks(macro, file, "#define", "while") == "//")
        }
    }

    /// The table and the lexer agree on what a comment is
    @Test func theMarksOfEveryLanguageMakeAComment() {
        let text = "one\n  two\nthree\n"
        for language in Language.all where !language.lineComments.isEmpty || language.blockComment != nil {
            for range in [NSRange(location: 0, length: 3), NSRange(location: 4, length: 5), NSRange(location: 0, length: 15)] {
                guard let marks = language.commentMarks(for: range, in: text) else { Issue.record("\(language.name) \(range)"); continue }
                let lines = (text as NSString).substring(with: range), new = marks.toggled(lines)
                let commented = (text as NSString).replacingCharacters(in: range, with: new.text)
                let back = language.commentMarks(for: NSRange(location: range.location, length: new.text.utf16.count), in: commented)
                #expect(new.adds && back?.toggled(new.text).text == lines, "\(language.name)")
            }
        }
    }

    /// Blade takes these parts out before it looks for comments
    @Test func thePartsATemplateDoesNotReadHaveNoCommentOfIt() {
        let blade = "@php\n    $a = 1;\n@endphp\n@php($b = 2)\n<p>c</p>\n@verbatim\n{{ d }}\n@endverbatim\n@@php\ne\n"
        for (first, last, mark) in [("$a", "$a", "//"), ("@php", "@php", "none"), ("@php", "@endphp", "{{--"), ("$b", "$b", "{{--"), ("<p>", "<p>", "{{--"), ("{{ d", "{{ d", "none"),
                                    ("@verbatim", "@verbatim", "none"), ("@verbatim", "@endverbatim", "{{--"), ("e\n", "e\n", "{{--")] {
            #expect(marks(blade, "a.blade.php", first, last) == mark, "\(first)")
        }
        #expect(marks("<script>\n@php\n$a = 1;\n@endphp\n</script>", "a.blade.php", "$a") == "//")
        #expect(marks("@php\n$a = '?>';\n@endphp\n", "a.blade.php", "$a") == "/*")
        for (open, close) in [("{% raw %}", "{% endraw %}"), ("{%- raw -%}", "{%- endraw -%}"), ("{%raw%}", "{%endraw%}"), ("{%-  raw %}", "{% endraw -%}")] {
            for file in ["a.liquid", "a.jinja2"] { #expect(marks("\(open)\n{{ a }}\n\(close)\n", file, "{{ a") == "none", "\(open) \(file)") }
        }
        // To speak of one is not to begin one
        for text in ["{{-- no @verbatim here --}}", "@@verbatim", "me@verbatim.io"] { #expect(marks("\(text)\n<p>\n", "a.blade.php", "<p>") == "{{--", "\(text)") }
        #expect(marks("{# no {% raw %} here #}\n<p>\n", "a.twig", "<p>") == "{#")
        #expect(marks("{% verbatim %}\n{{ a }}\n{% endverbatim %}\n{{ b }}", "a.twig", "{{ b") == "{#")
    }

    /// Theirs is not in what they make, which need not be a page (`data.json.erb`)
    @Test func aTemplateIsCommentedWithItsOwnComment() {
        for file in ["data.json.erb", "a.ejs"] {
            #expect(marks("{\n\"a\": 1\n}\n", file, "\"a\"") == "<%#")
            #expect(marks("<%# off %>\n", file, "off") == "<%#")
            #expect(marks("<%#off%>\n", file, "off") == "<%#")
            // Without its sign this one would be text
            #expect(marks("<%#= off %>\n", file, "off") == "none")
            #expect(marks("<%# off %> <%= b %>\n", file, "off") == "none")
        }
        #expect(marks("{{! off }}\n", "a.mustache", "off") == "{{!")
        // Eta has none that is short
        #expect(marks("<p>\n<%= b %>\n", "a.eta", "<p>") == "<!--")
        #expect(marks("<p>\n<%= b %>\n", "a.eta", "<%=") == "none")
    }

    @Test func aTextTooLongToBeReadHasNoneButTheOneOfItsOnlyLanguage() {
        let long = "<i>\n" + String(repeating: "abcdefghi\n", count: Lexer.limit / 10 + 1)
        for (file, mark) in [("a.php", "none"), ("a.html", "none"), ("a.xml", "<!--"), ("a.js", "none"), ("a.ts", "//")] { #expect(marks(long, file, "<i>") == mark, "\(file)") }
    }

    /// Through the editor: what cannot be made a comment stays as it is, with the selection
    @MainActor
    @Test func theEditorLeavesAloneWhatItCannotMakeAComment() throws {
        let dir = try TempDir()
        let controller = EditorController()
        func toggled(_ name: String, _ text: String, _ selection: NSRange) throws -> String {
            let document = try open(dir, name, text)
            controller.show(document, appearance: .system())
            controller.textView.setSelectedRange(selection)
            controller.perform(.toggleComment)
            if document.storage.string == text { #expect(controller.textView.selectedRange() == selection) }
            return document.storage.string
        }
        #expect(try toggled("a.php", "<?php echo $value; ?>\n", NSRange(location: 3, length: 0)) == "<?php echo $value; ?>\n")
        #expect(try toggled("b.php", "<p>a</p>\n<?php\n$a = 1;\n", NSRange(location: 15, length: 0)) == "<p>a</p>\n<?php\n// $a = 1;\n")
        #expect(try toggled("c.php", "<p>a</p>\n<?php\n$a = 1;\n", NSRange(location: 0, length: 0)) == "<!-- <p>a</p> -->\n<?php\n$a = 1;\n")
        #expect(try toggled("d.bat", "REMOVE.exe\n", NSRange(location: 0, length: 0)) == "REM REMOVE.exe\n")
        #expect(try toggled("e.erb", "<%# off %>\n", NSRange(location: 0, length: 0)) == "off\n")
        #expect(try toggled("f.erb", "<p>a</p>\n", NSRange(location: 0, length: 0)) == "<%# <p>a</p> %>\n")
        #expect(try toggled("g.blade.php", "@php\n  $a = 1;\n@endphp\n", NSRange(location: 8, length: 0)) == "@php\n  // $a = 1;\n@endphp\n")
    }

    /// Folded lines are among those a comment is made of. They come back as they were, also with an undo.
    @MainActor
    @Test func foldedLinesOfABatchFileKeepTheirText() throws {
        let dir = try TempDir()
        let text = "REMOVE a\n    REMOTE b\n    REM c\nREMOTE d\n"
        let document = try open(dir, "a.bat", text)
        let controller = EditorController()
        controller.show(document, appearance: .system())
        controller.textView.setSelectedRange(NSRange(location: 0, length: 0))
        controller.perform(.fold)
        #expect(!document.folds.isEmpty)
        controller.textView.selectAll(nil)
        document.undoManager.beginUndoGrouping()
        controller.perform(.toggleComment)
        document.undoManager.endUndoGrouping()
        let commented = "REM REMOVE a\nREM     REMOTE b\nREM     REM c\nREM REMOTE d\n"
        #expect(document.storage.string == commented)
        document.undoManager.undo()
        #expect(document.storage.string == text)
        document.undoManager.redo()
        #expect(document.storage.string == commented)
        controller.textView.selectAll(nil)
        controller.perform(.toggleComment)
        #expect(document.storage.string == text)
    }

    @MainActor
    private func open(_ dir: TempDir, _ name: String, _ text: String) throws -> Document {
        var access = FileAccess()
        return Document(location: access.open(try dir.file(name, text)), environment: .quiet)
    }
}
