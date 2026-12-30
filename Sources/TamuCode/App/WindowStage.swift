import AppKit
import SwiftUI

/// What a window has of its own: its projects, the editor and the viewers they share, and what is attached to the
/// window itself. (What there is one of in the app is in `AppContext`.)
@MainActor
@Observable
final class WindowContext {
    @ObservationIgnored let projects: Projects
    @ObservationIgnored let icons: IconLibrary
    /// The project in front. Another one can take its place at any time: ask again, do not keep it.
    var workspace: Workspace { projects.workspace }
    private(set) var isFullScreen = false
    /// The window's buttons are over the first row: always, but in full screen only while the pointer is at the top
    var hasButtons: Bool { !isFullScreen || showsButtons }
    private var showsButtons = false
    @ObservationIgnored private let buttons = FullScreenButtons()

    @ObservationIgnored private(set) weak var window: NSWindow?
    @ObservationIgnored fileprivate private(set) var isLeavingFullScreen = false
    /// The window is to go out of sight when it has left full screen: it cannot before
    @ObservationIgnored fileprivate var isPutAway = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    /// Closing a window asks about its unsaved edits first, while it is still there. Closing the only one asks to
    /// quit. Not from inside the window's own callback: the question is a modal dialog.
    @ObservationIgnored private(set) lazy var closeGuard = WindowCloseGuard { [weak self] in
        DispatchQueue.main.async {
            guard let self, let windows = self.projects.windows else { return }
            if windows.list.count > 1 { windows.close(self.projects) } else { NSApp.terminate(nil) }
        }
    } onStayingFullScreen: { [weak self] in
        guard let self else { return }
        self.fillsScreen()
        guard self.isPutAway else { return }
        self.isPutAway = false
        // When it had been on its way out already, it went out of sight at once
        guard self.window?.isVisible == true else { return }
        self.projects.windows?.isStillThere(self.projects)
        if self.window?.isKeyWindow == true { self.projects.windows?.becameKey(self.projects) }
    }
    @ObservationIgnored private(set) lazy var sidebarSwipe = SidebarSwipe(projects: projects)
    /// The editor's views are created when the window first shows them, not at launch
    @ObservationIgnored private(set) lazy var editor: EditorController = {
        let editor = EditorController()
        projects.editor = editor
        return editor
    }()
    /// Created when a tab first shows a viewer
    @ObservationIgnored private(set) lazy var viewers: ViewerController = {
        let viewers = ViewerController()
        projects.viewers = viewers
        return viewers
    }()

    init(projects: Projects, icons: IconLibrary) {
        self.projects = projects
        self.icons = icons
    }

    isolated deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    /// Whether this is the tab the window is about. SwiftUI updates a view once more while it takes it away, with a tab
    /// that can be in another window by then: that must not get an editor or a viewer here again.
    func shows(_ tab: Tab) -> Bool { workspace.activeTab === tab }

    /// The views are in this window
    func attach(to window: NSWindow) {
        closeGuard.attach(to: window)
        sidebarSwipe.attach(to: window)
        guard self.window !== window else { return }
        self.window = window
        // The scene's window. The system puts it where it was itself, and it can have the projects of another one now.
        // It is not on the screen yet at this point of the launch.
        if projects === projects.windows?.first, let saved = projects.savedFrame { window.setFrame(from: saved) }
        WindowButtons.place(in: window)
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        observe(NSWindow.didBecomeKeyNotification) { if !$0.isPutAway { $0.projects.windows?.becameKey($0.projects) } }
        observe(NSWindow.willEnterFullScreenNotification) { $0.projects.savedFrame = $0.window?.frameDescriptor }
        // From when the buttons are gone from the window until they are back in it
        observe(NSWindow.didEnterFullScreenNotification) { $0.fillsScreen() }
        observe(NSWindow.willExitFullScreenNotification) {
            $0.isFullScreen = false
            $0.isLeavingFullScreen = true
            $0.showsButtons = false
            $0.buttons.leave()
        }
        observe(NSWindow.didExitFullScreenNotification) {
            $0.isLeavingFullScreen = false
            guard $0.isPutAway else { return }
            $0.isPutAway = false
            $0.window?.orderOut(nil)
        }
    }

    private func fillsScreen() {
        guard let window else { return }
        isFullScreen = true
        isLeavingFullScreen = false
        buttons.enter(window) { [weak self] in self?.showsButtons = $0 }
    }

    private func observe(_ name: Notification.Name, _ act: @escaping @MainActor (WindowContext) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { act(self) } }
        })
    }
}

/// Puts the app's windows on the screen. The first is the one of the app's scene (`TamuCodeApp`): SwiftUI makes it,
/// and it is only put out of sight when it is closed before the others. The others are made here. (A second scene
/// would open windows on its own for every "open" event of Finder.)
@MainActor
final class WindowStage: WindowPresenter {
    private let first: Projects
    private let icons: IconLibrary
    private var contexts: [ObjectIdentifier: WindowContext] = [:]

    init(first: Projects, icons: IconLibrary) {
        self.first = first
        self.icons = icons
    }

    func context(of projects: Projects) -> WindowContext {
        if let context = contexts[ObjectIdentifier(projects)] { return context }
        let context = WindowContext(projects: projects, icons: icons)
        contexts[ObjectIdentifier(projects)] = context
        return context
    }

    func present(_ projects: Projects, at place: CGPoint?) {
        let context = context(of: projects)
        // The scene's own window comes by itself, if it is not there yet
        guard let window = context.window ?? (projects === first ? nil : makeWindow(for: context)) else { return }
        context.isPutAway = false
        if let place { window.setFrame(Self.frame(ofSize: window.frame.size, pointer: place), display: false) }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    func dismiss(_ projects: Projects) {
        guard let context = contexts[ObjectIdentifier(projects)], let window = context.window else { return }
        if projects !== first {
            contexts[ObjectIdentifier(projects)] = nil
            window.close()
        } else {
            context.isPutAway = context.isFullScreen || context.isLeavingFullScreen
            if context.isFullScreen { window.toggleFullScreen(nil) } else { window.orderOut(nil) }
        }
    }

    func frame(of projects: Projects) -> String? {
        guard let context = contexts[ObjectIdentifier(projects)], let window = context.window, !context.isFullScreen else {
            return projects.savedFrame
        }
        return window.frameDescriptor
    }

    func window(withTitleBarAt place: CGPoint, behind front: Projects?) -> Projects? {
        let above = front.flatMap { contexts[ObjectIdentifier($0)]?.window?.windowNumber } ?? 0
        let number = NSWindow.windowNumber(at: place, belowWindowWithWindowNumber: above)
        return contexts.values.first {
            guard let window = $0.window, window.windowNumber == number else { return false }
            return place.y > window.frame.maxY - Theme.Metrics.titleBarHeight
        }?.projects
    }

    func setSeeThrough(_ isSeeThrough: Bool, _ projects: Projects) {
        let window = contexts[ObjectIdentifier(projects)]?.window, alpha = isSeeThrough ? Theme.Metrics.joiningAlpha : 1
        if window?.alphaValue != alpha { window?.alphaValue = alpha }
    }

    /// A window like the one of the scene, which is not on the screen yet
    func makeWindow(for context: WindowContext) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: Theme.Metrics.windowDefault),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.isRestorable = false // the session brings it back
        window.tabbingMode = .disallowed
        window.collectionBehavior = .fullScreenPrimary
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.contentMinSize = Theme.Metrics.windowMinimum
        window.contentMinSize.height += Theme.Metrics.titleBarHeight
        let host = NSHostingView(rootView: MainWindow(context: context))
        host.sceneBridgingOptions = .title
        window.contentView = host
        if let saved = context.projects.savedFrame {
            window.setFrame(from: saved)
        } else if let other = NSApp.orderedWindows.first(where: { shown in contexts.values.contains { $0.window === shown } }),
                  other !== window, !other.styleMask.contains(.fullScreen) {
            // As large as the one before, and a little further down
            window.setFrame(other.frame, display: false)
            window.setFrameTopLeftPoint(window.cascadeTopLeft(from: NSPoint(x: other.frame.minX, y: other.frame.maxY)))
        } else {
            window.center()
        }
        return window
    }

    /// Where a window goes whose tab was let go of at `pointer`: the title bar under it, and all of it on that
    /// screen as far as it fits
    static func frame(ofSize size: CGSize, pointer: CGPoint) -> CGRect {
        let wanted = CGRect(x: pointer.x - Theme.Metrics.windowButtonsWidth - 60,
                            y: pointer.y + Theme.Metrics.titleBarHeight / 2 - size.height, width: size.width, height: size.height)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main else { return wanted }
        return fit(wanted, into: screen.visibleFrame)
    }

    /// Its top left corner stays on the screen when it is too large
    static func fit(_ frame: CGRect, into room: CGRect) -> CGRect {
        var frame = frame
        frame.origin.x = max(min(frame.minX, room.maxX - frame.width), room.minX)
        frame.origin.y = min(max(frame.minY, room.minY), room.maxY - frame.height)
        return frame
    }
}
