import Foundation
import Testing
import TamuCore

private func kinds(_ code: String, _ ext: String) -> [(String, TokenKind)] {
    let lang = Language.detect(URL(fileURLWithPath: "x.\(ext)"))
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

    @Test func unknownExtensionIsPlainText() {
        #expect(Language.detect(URL(fileURLWithPath: "a.unknownext")).name == "Plain Text")
        #expect(Language.detect(URL(fileURLWithPath: "/p/Makefile")).name == "Makefile")
    }
}
