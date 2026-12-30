import Foundation
import Testing
import TamuCore

@Suite struct FileAccessTests {
    @Test func fileInTheFolderMayReadTheWholeFolder() throws {
        let dir = try TempDir()
        let page = try dir.file("site/index.html")
        let style = try dir.file("site/css/main.css")
        var access = FileAccess()
        access.selectFolder(dir.url)
        let location = access.open(page)
        #expect(location.file == page)
        #expect(location.readableFolder == dir.url)
        #expect(location.relativePath == "site/index.html")
        #expect(location.mayRead(style))
        #expect(access.standaloneFiles.isEmpty)
    }

    /// A combining mark makes one character with the slash before it. A path is not made of characters.
    @Test func aNameThatStartsWithACombiningMarkIsBelowItsFolder() throws {
        let folder = URL(fileURLWithPath: "/w/repo")
        func relative(_ path: String) -> String? { FilePath.relative(URL(fileURLWithPath: path), to: folder) }
        #expect(relative("/w/repo/a.txt") == "a.txt")
        #expect(relative("/w/repo/\u{301}a.txt") == "\u{301}a.txt")
        #expect(relative("/w/repo/\u{301}sub/a.txt") == "\u{301}sub/a.txt")
        #expect(relative("/w/repo/sub/\u{3099}a.txt") == "sub/\u{3099}a.txt")
        #expect(relative("/w/repo2/a.txt") == nil)
        #expect(relative("/w/repo\u{301}/a.txt") == nil)
        #expect(relative("/w/a.txt") == nil)
        #expect(relative("/w/repo") == nil)
        #expect(FilePath.relative(URL(fileURLWithPath: "/\u{301}a.txt"), to: URL(fileURLWithPath: "/")) == "\u{301}a.txt")

        let dir = try TempDir()
        var access = FileAccess()
        access.selectFolder(dir.url)
        #expect(access.open(try dir.file("\u{301}a.txt")).relativePath == "\u{301}a.txt")
        #expect(access.standaloneFiles.isEmpty)
    }

    /// A name with an accent or a voiced sound mark can be written in two ways, and the same folder comes in
    /// one from here (`URL`, `realpath`) and in the other from there (git, the file system's events)
    @Test func aFolderIsTheSameHoweverItsNameIsWritten() throws {
        let composed = "プロジェクト é", apart = composed.decomposedStringWithCanonicalMapping
        #expect(Array(composed.utf8) != Array(apart.utf8))
        for (path, folder) in [(composed, apart), (apart, composed), (composed, composed), (apart, apart)] {
            #expect(FilePath.isBelow("/w/\(path)/a.txt", "/w/\(folder)"))
            #expect(FilePath.isBelow("/w/\(path)/\u{301}a.txt", "/w/\(folder)"))
            #expect(!FilePath.isBelow("/w/\(path)2/a.txt", "/w/\(folder)"))
            #expect(!FilePath.isBelow("/w/\(path)", "/w/\(folder)"))
            #expect(FilePath.relative(URL(fileURLWithPath: "/w/\(path)/sub/a.txt"), to: URL(fileURLWithPath: "/w/\(folder)")) == "sub/a.txt")
        }
        // As the disk has it: `mkdir` keeps the bytes it is given
        let dir = try TempDir()
        for name in [composed, apart + "2"] {
            #expect(mkdir(dir.url.path + "/" + name, 0o755) == 0)
            let folder = dir.url.path + "/" + name
            let file = FilePath.canonical(try dir.file(name + "/a.txt"))
            #expect(FilePath.isBelow(file.path, folder))
            #expect(FilePath.isBelow(folder + "/a.txt", FilePath.canonical(URL(fileURLWithPath: folder)).path))
        }
    }

    /// A page opened from Finder shows with the stylesheet and images next to it, and with nothing from
    /// further up
    @Test func fileOpenedOnItsOwnMayReadTheFolderItIsIn() throws {
        let dir = try TempDir()
        let other = try TempDir()
        let outside = try TempDir()
        let page = try other.file("site/index.html")
        let style = try other.file("site/main.css")
        let image = try other.file("site/img/logo.png")
        let above = try other.file("notes.txt")
        let link = try other.link("site/leak.txt", to: try outside.file("secret.txt").path)
        var access = FileAccess()
        access.selectFolder(dir.url)
        let location = access.open(page)
        #expect(location.readableFolder == nil)
        #expect(location.relativePath == nil)
        #expect(location.relatedFilesFolder == other.path("site"))
        #expect(location.mayRead(page))
        #expect(location.mayRead(style))
        #expect(location.mayRead(image))
        #expect(!location.mayRead(above))
        #expect(!location.mayRead(link))
        #expect(!location.mayRead(try dir.file("in-the-selected-folder.txt")))
        #expect(access.standaloneFiles == [page])
        // Opening it again does not list it twice, and closing forgets it
        _ = access.open(page)
        #expect(access.standaloneFiles == [page])
        access.close(location)
        #expect(access.standaloneFiles.isEmpty)
    }

    /// A file that merely lies in the home folder does not open the whole home folder up
    @Test func foldersThatHoldTooMuchAreNotOpenedUp() throws {
        let home = try TempDir()
        #expect(DocumentLocation.holdsTooMuch(URL(fileURLWithPath: "/")))
        #expect(DocumentLocation.holdsTooMuch(home.url, home: home.url))
        #expect(!DocumentLocation.holdsTooMuch(try home.folder("Documents"), home: home.url))
        #expect(DocumentLocation.holdsTooMuch(FileManager.default.homeDirectoryForCurrentUser))
    }

    @Test func withoutAFolderEveryFileIsOnItsOwn() throws {
        let dir = try TempDir()
        let file = try dir.file("a.txt")
        var access = FileAccess()
        #expect(access.open(file).readableFolder == nil)
    }

    @Test func linkLeadingOutOfTheFolderIsNotReadable() throws {
        let dir = try TempDir()
        let outside = try TempDir()
        let secret = try outside.file("secret.css")
        let page = try dir.file("index.html")
        let link = try dir.link("theme.css", to: secret.path)
        var access = FileAccess()
        access.selectFolder(dir.url)
        #expect(!access.open(page).mayRead(link))
    }

    @Test func pathsAreCanonical() throws {
        let dir = try TempDir()
        let real = try dir.file("real/a.txt")
        try dir.link("alias", to: "real")
        var access = FileAccess()
        access.selectFolder(dir.path("alias"))
        #expect(access.folder == dir.path("real"))
        // A file reached through the link is the same document as the one reached directly
        #expect(access.open(dir.path("alias/a.txt")).file == real)
    }

    @Test func selectingAFolderForgetsFilesOpenedOnTheirOwn() throws {
        let dir = try TempDir()
        let other = try TempDir()
        var access = FileAccess()
        _ = access.open(try other.file("a.txt"))
        access.selectFolder(dir.url)
        #expect(access.standaloneFiles.isEmpty)
        // The same file is now below the selected folder
        access.selectFolder(other.url)
        #expect(access.open(other.path("a.txt")).readableFolder == other.url)
    }
}
