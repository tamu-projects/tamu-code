import AppKit

/// The window's three buttons in full screen.
///
/// The system keeps them there, with the title bar they are in, in a strip of its own, and slides that in over the
/// window's first row when the pointer goes to the top of the screen. Here they get a capsule of glass to lie on,
/// and the row is told when they are there, so that it can make room for them. The rest of the strip would hide the
/// row: it is not drawn, and passes the clicks on.
///
/// Where the buttons are in the views of the system is looked up, and nothing is done where that is another place
/// than expected: then the strip looks as the system makes it.
@MainActor
final class FullScreenButtons {
    /// The glass, and what passes the clicks on
    private var added: [NSView] = []
    /// What the system draws behind and over the title bar
    private var hidden: [NSView] = []
    private var observation: NSKeyValueObservation?

    /// The window fills the screen now
    func enter(_ window: NSWindow, onShown: @escaping @MainActor (Bool) -> Void) {
        leave()
        guard let close = window.standardWindowButton(.closeButton), let zoom = window.standardWindowButton(.zoomButton),
              let bar = close.superview, let strip = bar.window, strip !== window else { return }
        // The buttons go to their place in the row when the bar is laid out (`WindowButtons`)
        bar.layoutSubtreeIfNeeded()
        let room = Theme.Metrics.windowButtonsGlass
        let glass = NSGlassEffectView(frame: close.frame.union(zoom.frame).insetBy(dx: -room.width, dy: -room.height))
        glass.cornerRadius = glass.frame.height / 2
        let around = PassingView(to: window)
        around.frame = bar.bounds
        around.autoresizingMask = [.width, .height]
        bar.addSubview(glass, positioned: .below, relativeTo: close)
        bar.addSubview(around, positioned: .below, relativeTo: glass)
        added = [glass, around]
        hidden = bar.superview?.subviews.filter { $0 !== bar && !$0.isHidden } ?? []
        for view in hidden { view.isHidden = true }
        observation = strip.observe(\.alphaValue, options: [.initial, .new]) { _, change in
            MainActor.assumeIsolated { onShown((change.newValue ?? 0) > 0) }
        }
    }

    func leave() {
        observation = nil
        for view in added { view.removeFromSuperview() }
        added = []
        for view in hidden { view.isHidden = false }
        hidden = []
    }
}

/// Takes the clicks and drags in its own window, and has another window get them at the same place of the screen
final class PassingView: NSView {
    private weak var target: NSWindow?
    private weak var scrolled: NSScrollView?
    /// Replaced by tests
    var send: (NSEvent) -> Void = { NSApp.postEvent($0, atStart: false) }

    init(to target: NSWindow) {
        self.target = target
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) { pass(event) }
    override func mouseDragged(with event: NSEvent) { pass(event) }
    override func mouseUp(with event: NSEvent) { pass(event) }
    override func rightMouseDown(with event: NSEvent) { pass(event) }
    override func rightMouseDragged(with event: NSEvent) { pass(event) }
    override func rightMouseUp(with event: NSEvent) { pass(event) }

    /// The row of the tabs can be scrolled. An event of this kind cannot be made for another window, so the scroll view
    /// that lies there gets this one. (SwiftUI's views in it do not hand it on.) What the fingers begin on the trackpad
    /// goes on where it began, wherever the pointer is by then, until the scrolling ends that goes on by itself after
    /// they are lifted: the system hands all of it to one view as well.
    override func scrollWheel(with event: NSEvent) {
        let isWheel = event.phase.isEmpty && event.momentumPhase.isEmpty
        if isWheel || event.phase.contains(.began) || event.phase.contains(.mayBegin) {
            let view = place(of: event).flatMap { target?.contentView?.hitTest($0) }
            scrolled = view as? NSScrollView ?? view?.enclosingScrollView
        }
        scrolled?.scrollWheel(with: event)
    }

    /// In the window below
    private func place(of event: NSEvent) -> CGPoint? {
        guard let window, let target else { return nil }
        return target.convertPoint(fromScreen: window.convertPoint(toScreen: event.locationInWindow))
    }

    private func pass(_ event: NSEvent) {
        guard let target, let place = place(of: event) else { return }
        if let passed = NSEvent.mouseEvent(with: event.type, location: place, modifierFlags: event.modifierFlags,
                                           timestamp: event.timestamp, windowNumber: target.windowNumber, context: nil,
                                           eventNumber: event.eventNumber, clickCount: event.clickCount,
                                           pressure: event.pressure) { send(passed) }
    }
}
