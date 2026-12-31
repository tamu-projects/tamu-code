import Foundation
import Testing
import TamuCore

@Suite struct ViewerKindTests {
    private func kind(_ name: String) -> ViewerKind? { ViewerKind.of(URL(fileURLWithPath: "/w/" + name)) }

    @Test func textFilesWithAPreviewStayDocuments() {
        for name in ["index.html", "page.HTM", "README.md", "notes.markdown", "data.csv", "logo.svg"] {
            #expect(kind(name)?.isTextBacked == true, "\(name)")
        }
    }

    /// The others cost more to show (a web view for a page), or are read as text first
    @Test func onlyAPictureInTextOpensWithItsPreview() {
        #expect(ViewerKind.allCases.filter(\.opensBesideText) == [.svg])
    }

    @Test func viewOnlyFilesAreNeverDocuments() {
        for name in ["paper.pdf", "photo.PNG", "a.jpg", "a.jpeg", "a.gif", "a.webp", "a.heic", "book.xlsx",
                     "letter.docx", "scene.usdz", "scene.usd", "scene.usda", "scene.usdc", "mesh.obj", "part.stl",
                     "scan.ply", "cache.abc"] {
            #expect(kind(name)?.isTextBacked == false, "\(name)")
        }
    }

    @Test func ordinarySourceFilesHaveNoViewer() {
        #expect(kind("main.swift") == nil)
        #expect(kind("Makefile") == nil)
        #expect(kind("model.gltf") == nil) // not supported in the first version
    }
}
