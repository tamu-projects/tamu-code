import AppKit

/// Answers the items the app adds to Finder's menu for folders (services, declared under `NSServices` in the
/// Info.plist that `scripts/bundle.sh` writes). The system launches the app for them if need be.
@MainActor
final class FolderService: NSObject {
    private let open: ([URL], _ apart: Bool) -> Void

    /// `apart`: each folder is to have a window of its own
    init(open: @escaping ([URL], _ apart: Bool) -> Void) {
        self.open = open
    }

    // Their names are the `NSMessage` of the Info.plist. Finder waits until they return, so `open` must not bring
    // up a question before they do.

    @objc func openFolders(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>?) {
        open(from: pasteboard, apart: false)
    }

    @objc func openFoldersApart(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>?) {
        open(from: pasteboard, apart: true)
    }

    private func open(from pasteboard: NSPasteboard, apart: Bool) {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        if let urls, !urls.isEmpty { open(urls, apart) }
    }
}
