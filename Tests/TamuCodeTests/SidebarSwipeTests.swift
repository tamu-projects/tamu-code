import AppKit
import class SwiftUI.NSHostingView
import Testing
import TamuCore
@testable import TamuCode

/// Two fingers moving sideways on the trackpad. The events are made here and handed to a view; none is sent to the
/// system. What a scroll view does with a gesture it can use itself is not tested: it then waits for more events
/// from the trackpad, which do not come.
@MainActor
@Suite struct SidebarSwipeTests {
    /// An event of a scroll gesture, as the trackpad makes them. With "natural scrolling" (the system's default) what
    /// is scrolled goes the way of the fingers; the event tells that it was turned round for that.
    private func scroll(_ phase: CGScrollPhase, dx: Int32 = 0, dy: Int32 = 0, natural: Bool = true) throws -> NSEvent {
        let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                         wheel1: dy, wheel2: dx, wheel3: 0))
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
        // The field has no name in the headers
        event.setIntegerValueField(try #require(CGEventField(rawValue: 137)), value: natural ? 1 : 0)
        let made = try #require(NSEvent(cgEvent: event))
        try #require(made.isDirectionInvertedFromDevice == natural)
        return made
    }

    /// The fingers move on
    private func move(_ swipe: SidebarSwipe, _ dx: CGFloat, _ dy: CGFloat = 0) {
        swipe.follow(CGVector(dx: dx, dy: dy), phase: .changed, momentum: [])
    }

    @Test func theSidebarFollowsTheFingersOnceTheyWentFarEnough() throws {
        let h = try WorkspaceHarness(), workspace = h.workspace
        let swipe = SidebarSwipe(projects: h.projects)
        workspace.sidebarVisible = false
        swipe.scrollWheel(with: try scroll(.began, dx: 10))
        move(swipe, 20, 2)
        #expect(!workspace.sidebarVisible)
        move(swipe, 10)
        #expect(workspace.sidebarVisible)
        // Back again without lifting them
        move(swipe, -30)
        #expect(workspace.sidebarVisible)
        move(swipe, -10)
        #expect(!workspace.sidebarVisible)
    }

    /// Whatever the user chose for the direction of scrolling, it is the fingers that count
    @Test(arguments: [true, false])
    func toTheRightIsWhereTheFingersGo(natural: Bool) throws {
        let h = try WorkspaceHarness()
        let swipe = SidebarSwipe(projects: h.projects)
        h.workspace.sidebarVisible = false
        let event = try scroll(.began, dx: natural ? 35 : -35, dy: natural ? 5 : -5, natural: natural)
        #expect(SidebarSwipe.fingers(in: event) == CGVector(dx: 35, dy: 5))
        swipe.scrollWheel(with: event)
        move(swipe, 10)
        #expect(h.workspace.sidebarVisible)
    }

    /// A short, quick swipe: most of the way comes after the fingers were lifted
    @Test func aFlickGetsThereByItsMomentumAndThenIsOver() throws {
        let h = try WorkspaceHarness(), workspace = h.workspace
        let swipe = SidebarSwipe(projects: h.projects)
        swipe.scrollWheel(with: try scroll(.began, dx: -12))
        swipe.follow(.zero, phase: .ended, momentum: [])
        swipe.follow(CGVector(dx: -18, dy: 0), phase: [], momentum: .began)
        #expect(workspace.sidebarVisible)
        swipe.follow(CGVector(dx: -15, dy: 0), phase: [], momentum: .changed)
        #expect(!workspace.sidebarVisible)
        // What still comes does not hide a sidebar that the user brought back meanwhile
        workspace.perform(.toggleSidebar)
        swipe.follow(CGVector(dx: -200, dy: 0), phase: [], momentum: .changed)
        #expect(workspace.sidebarVisible)
    }

    @Test func whatIsNoSwipeDoesNothing() throws {
        let h = try WorkspaceHarness()
        let swipe = SidebarSwipe(projects: h.projects)
        // Nothing has begun here: the gesture belongs to a view that scrolls
        move(swipe, -100)
        // Up and down, drifting to the side
        swipe.scrollWheel(with: try scroll(.began, dy: 10))
        move(swipe, -60, 200)
        // A gesture that is over, and a mouse wheel after it
        swipe.scrollWheel(with: try scroll(.began, dx: -10))
        swipe.follow(CGVector(dx: -100, dy: 0), phase: [], momentum: [])
        move(swipe, -100)
        // One that the system took back
        swipe.scrollWheel(with: try scroll(.began, dx: -30))
        swipe.follow(CGVector(dx: -30, dy: 0), phase: .cancelled, momentum: [])
        move(swipe, -100)
        // Another gesture has begun, for somebody else
        swipe.scrollWheel(with: try scroll(.began, dx: -10))
        swipe.follow(CGVector(dx: -5, dy: 0), phase: .began, momentum: [])
        move(swipe, -100)
        #expect(h.workspace.sidebarVisible)
    }

    /// The gesture is meant for the project it began in. Its momentum goes on while the user goes to another one.
    @Test func aSwipeIsOverWhenAnotherProjectIsShown() throws {
        let h = try WorkspaceHarness(), other = try TempDir()
        let first = h.projects.front
        #expect(h.projects.open(other.url))
        let second = h.projects.workspace
        #expect(h.projects.show(first))
        let swipe = SidebarSwipe(projects: h.projects)
        swipe.scrollWheel(with: try scroll(.began, dx: -12))
        swipe.follow(.zero, phase: .ended, momentum: [])
        h.projects.showNeighbor(by: 1)
        #expect(h.projects.workspace === second)
        swipe.follow(CGVector(dx: -100, dy: 0), phase: [], momentum: .began)
        #expect(second.sidebarVisible)
        // Nor does the rest reach the first, when the user is back there in time
        #expect(h.projects.show(first))
        swipe.follow(CGVector(dx: -100, dy: 0), phase: [], momentum: .changed)
        #expect(h.workspace.sidebarVisible)
    }

    @Test func itStaysBehindTheWindowWithoutBreakingTheChain() throws {
        let h = try WorkspaceHarness(folder: false)
        let swipe = SidebarSwipe(projects: h.projects)
        let window = NSWindow(), controller = NSResponder(), between = NSResponder(), other = NSResponder()
        window.nextResponder = controller
        swipe.attach(to: window)
        #expect(window.nextResponder === swipe && swipe.nextResponder === controller)

        // Somebody put a responder of their own before it: put in again, it would be its own successor
        between.nextResponder = swipe
        window.nextResponder = between
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        #expect(window.nextResponder === between && between.nextResponder === swipe && swipe.nextResponder === controller)

        // Somebody took it out
        window.nextResponder = other
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        #expect(window.nextResponder === swipe && swipe.nextResponder === other)
        window.nextResponder = nil
    }

    /// Whoever comes before it in the chain has no hold on it, and would go on to where it was
    @Test(arguments: [false, true])
    func itLeavesTheChainWhenItGoes(behindAnother: Bool) throws {
        let h = try WorkspaceHarness(folder: false)
        let window = NSWindow(), controller = NSResponder(), between = NSResponder()
        window.nextResponder = controller
        do {
            let swipe = SidebarSwipe(projects: h.projects)
            swipe.attach(to: window)
            #expect(window.nextResponder === swipe)
            if behindAnother {
                between.nextResponder = swipe
                window.nextResponder = between
            }
        }
        #expect((behindAnother ? between : window).nextResponder === controller)
        window.nextResponder = nil
        between.nextResponder = nil
    }

    /// Through the views of the window, from the ones the pointer is over most of the time
    @Test func aSwipeOverTheFilesTheEditorOrTheSearchReachesTheSidebar() async throws {
        let dir = try TempDir(), scratch = try ScratchDefaults()
        let app = AppContext(arguments: [dir.url.path, try dir.file("a.txt", "a\n").path], defaults: scratch.defaults,
                             settingsFile: nil, iconStore: nil, iconCache: nil)
        let context = app.first
        let host = NSHostingView(rootView: MainWindow(context: context))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 500), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        let editor = context.editor.scrollView, workspace = context.workspace
        /// The scroll view of the sidebar's panel
        func panel() -> NSScrollView? {
            func all(_ view: NSView) -> [NSScrollView] {
                ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(all)
            }
            return all(host).first { $0 !== editor && $0.frame.width < 400 && $0.frame.height > 200 }
        }
        func until(_ condition: () -> Bool) async throws {
            try await settle {
                host.layoutSubtreeIfNeeded()
                return condition()
            }
        }
        /// A whole gesture. Nothing of it is left for the next one: that has to come through its own view.
        func swipe(_ dx: Int32, over view: NSView) throws {
            view.scrollWheel(with: try scroll(.began, dx: dx))
            move(context.sidebarSwipe, CGFloat(dx) * 5)
            view.scrollWheel(with: try scroll(.ended))
            context.sidebarSwipe.follow(.zero, phase: [], momentum: .ended)
            let shown = workspace.sidebarVisible
            move(context.sidebarSwipe, shown ? -100 : 100)
            #expect(workspace.sidebarVisible == shown)
        }

        try await until { editor.window === window && panel() is FileTreeView }
        try swipe(-10, over: try #require(panel()))
        #expect(!workspace.sidebarVisible)
        try await until { panel() == nil }
        try swipe(-10, over: editor)
        #expect(!workspace.sidebarVisible)
        try swipe(10, over: editor)
        #expect(workspace.sidebarVisible)

        workspace.panel = .search
        workspace.search.query = "a"
        try await until { panel() != nil && !(panel() is FileTreeView) }
        try swipe(-10, over: try #require(panel()))
        #expect(!workspace.sidebarVisible)
    }
}
