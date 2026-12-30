import AppKit

/// Two fingers that move to the right on the trackpad show the sidebar, and to the left hide it.
///
/// Only where nothing under the pointer goes that way by itself: long lines scroll as they always did. Which of the
/// two it is, AppKit decides when the gesture begins. A scroll view that has nothing left to scroll in the direction
/// of the fingers hands the gesture up the responder chain, if somebody there asks for it. This object does, from
/// the chain's end, behind the window.
///
/// It is handed only the beginning by some views (SwiftUI's scroll views keep the rest to themselves), so the
/// fingers are followed by watching the app's scroll events until the gesture is over.
final class SidebarSwipe: NSResponder {
    /// How far the fingers go before the sidebar comes or goes, in points
    static let distance: CGFloat = 40

    private let projects: Projects
    /// The project the gesture began in, and is meant for
    private weak var workspace: Workspace?
    /// How far the fingers went since the gesture began, or since it last did something
    private var way = CGVector.zero
    private var monitor: Any?
    private var observer: NSObjectProtocol?
    private weak var window: NSWindow?

    init(projects: Projects) {
        self.projects = projects
        super.init()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Whoever comes before this object in the chain does not hold on to it, nor notice when it goes
    isolated deinit {
        stop()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        if let window { predecessor(from: window)?.nextResponder = nextResponder }
    }

    /// Puts this object behind the window, and puts it back when the window becomes key: SwiftUI may have set a
    /// next responder of its own meanwhile. Whoever made this object has to keep it.
    func attach(to window: NSWindow) {
        self.window = window
        install(behind: window)
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window,
                                                          queue: .main) { [weak self, weak window] _ in
            MainActor.assumeIsolated {
                if let self, let window { self.install(behind: window) }
            }
        }
    }

    private func install(behind window: NSWindow) {
        // In the chain already, maybe not right behind the window: put in once more, it would be a circle
        guard predecessor(from: window) == nil else { return }
        nextResponder = window.nextResponder
        window.nextResponder = self
    }

    /// The responder this object comes after in the window's chain; nil when it is not in it
    private func predecessor(from window: NSWindow) -> NSResponder? {
        var responder: NSResponder? = window
        while let here = responder, here.nextResponder !== self { responder = here.nextResponder }
        return responder
    }

    override func wantsForwardedScrollEvents(for axis: NSEvent.GestureAxis) -> Bool { axis == .horizontal }

    override func scrollWheel(with event: NSEvent) {
        if event.phase == .began { begin(with: event) }
        super.scrollWheel(with: event)
    }

    private func begin(with event: NSEvent) {
        stop()
        workspace = projects.workspace
        way = Self.fingers(in: event)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            // The monitor is called on the main thread. Take what is needed out of the event before entering
            // the main actor: NSEvent is not Sendable.
            let step = Self.fingers(in: event), phase = event.phase, momentum = event.momentumPhase
            MainActor.assumeIsolated { self?.follow(step, phase: phase, momentum: momentum) }
            return event
        }
    }

    /// Which way the fingers went. An event says which way to scroll, and that is the way of the fingers only with
    /// "natural scrolling" on in the system's settings.
    nonisolated static func fingers(in event: NSEvent) -> CGVector {
        let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        return CGVector(dx: sign * event.scrollingDeltaX, dy: sign * event.scrollingDeltaY)
    }

    /// One more event of the gesture. After the fingers were lifted the scrolling goes on for a while by itself
    /// (`momentum`): a short, quick swipe gets there with it. Whether it will is not known when they are lifted, so
    /// that is not yet the end. When it does not, the next scroll event, whatever it is, ends the gesture here.
    func follow(_ step: CGVector, phase: NSEvent.Phase, momentum: NSEvent.Phase) {
        guard monitor != nil else { return }
        // Another gesture, or a mouse wheel, which has no phases
        let isAnother = phase.contains(.began) || phase.contains(.mayBegin) || phase.isEmpty && momentum.isEmpty
        guard !isAnother, !phase.contains(.cancelled), let workspace, workspace === projects.workspace else { return stop() }
        way.dx += step.dx
        way.dy += step.dy
        let arrived = abs(way.dx) >= Self.distance && abs(way.dx) > 2 * abs(way.dy)
        if arrived {
            if workspace.sidebarVisible != (way.dx > 0) { workspace.perform(.toggleSidebar) }
            // From here on the fingers can also take it back
            way = .zero
        }
        if arrived && !momentum.isEmpty || momentum.contains(.ended) || momentum.contains(.cancelled) { stop() }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
