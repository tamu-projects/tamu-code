import AppKit
import Testing
@testable import TamuCode

/// The items in Finder's menu for folders
@MainActor
@Suite struct FolderServiceTests {
    private func opened(_ objects: [any NSPasteboardWriting], apart: Bool = false) throws -> [URL] {
        var opened: [URL] = []
        let service = FolderService {
            opened += $0
            #expect($1 == apart)
        }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.writeObjects(objects)
        if apart {
            service.openFoldersApart(pasteboard, userData: nil, error: nil)
        } else {
            service.openFolders(pasteboard, userData: nil, error: nil)
        }
        return opened
    }

    @Test func theFoldersThatWereSelectedAreOpened() throws {
        let one = try TempDir(), two = try TempDir()
        for apart in [false, true] {
            #expect(try opened([one.url as NSURL, two.url as NSURL], apart: apart).map(\.path) == [one.url.path, two.url.path])
        }
    }

    @Test func whatIsNoFileIsLeftAlone() throws {
        #expect(try opened(["/tmp" as NSString]).isEmpty)
        #expect(try opened([NSURL(string: "https://example.com/")!]).isEmpty)
    }

    /// The system finds the method by the name in the Info.plist, which nothing else compares with the code
    @Test func theInfoPlistNamesTheMethod() throws {
        let script = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../scripts/bundle.sh")
        let parts = try String(contentsOf: script, encoding: .utf8).components(separatedBy: "PLIST\n")
        try #require(parts.count == 3)
        let plist = try #require(PropertyListSerialization.propertyList(from: Data(parts[1].utf8), format: nil) as? [String: Any])
        let services = try #require(plist["NSServices"] as? [[String: Any]])
        #expect(services.count == 2)
        for service in services {
            let message = try #require(service["NSMessage"] as? String)
            #expect(FolderService { _, _ in }.responds(to: NSSelectorFromString("\(message):userData:error:")))
            // The title is a key of the tables the script writes for each language
            let title = try #require((service["NSMenuItem"] as? [String: String])?["default"])
            #expect(parts[0].components(separatedBy: "\"\(title)\" = ").count == 3)
        }
    }
}
