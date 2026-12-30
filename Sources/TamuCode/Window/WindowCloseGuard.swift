import AppKit
import SwiftUI

/// Turns a request to close a window into a call, before the window goes away.
///
/// The main window is the app's only scene, so closing it makes the app quit. Left alone, the question about
/// unsaved edits (`applicationShouldTerminate`) came up when the window was already gone. This object takes
/// the place of the window's delegate, refuses to close, and reports the request; the app then quits through
/// the ordinary path, or closes this window alone when there are others (`WindowContext`), with the window still
/// on screen while the user is asked.
///
/// Everything else the window asks its delegate is passed on to the delegate SwiftUI had set.
@MainActor
final class WindowCloseGuard: NSObject, NSWindowDelegate {
    private let onCloseRequest: @MainActor () -> Void
    /// The window was to leave full screen and could not. Only the delegate is told: there is no notification.
    private let onStayingFullScreen: @MainActor () -> Void
    /// The delegate this one replaced. Read from `responds(to:)`, which AppKit may call from anywhere; it is
    /// written only on the main thread, when the guard is put in place.
    nonisolated(unsafe) private var forwarded: NSObjectProtocol?
    private var observers: [NSObjectProtocol] = []

    init(onCloseRequest: @escaping @MainActor () -> Void, onStayingFullScreen: @escaping @MainActor () -> Void = {}) {
        self.onCloseRequest = onCloseRequest
        self.onStayingFullScreen = onStayingFullScreen
    }

    /// Puts the guard in place, and puts it back whenever the window becomes key or main: SwiftUI may set its
    /// own delegate again.
    func attach(to window: NSWindow) {
        install(on: window)
        guard observers.isEmpty else { return }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) {
                [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    if let self, let window { self.install(on: window) }
                }
            })
        }
    }

    private func install(on window: NSWindow) {
        guard window.delegate !== self else { return }
        forwarded = window.delegate
        window.delegate = self
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        onCloseRequest()
        return false
    }

    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        onStayingFullScreen()
        (forwarded as? NSWindowDelegate)?.windowDidFailToExitFullScreen?(window)
    }

    nonisolated override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || forwarded?.responds(to: selector) == true
    }

    nonisolated override func forwardingTarget(for selector: Selector!) -> Any? { forwarded }
}

/// Hands over the window the view ends up in, to what has to be attached to it (`WindowCloseGuard`, `SidebarSwipe`)
struct WindowHook: NSViewRepresentable {
    let attach: (NSWindow) -> Void

    func makeNSView(context: Context) -> HookView { HookView(attach: attach) }

    func updateNSView(_ view: HookView, context: Context) {}

    final class HookView: NSView {
        private let attach: (NSWindow) -> Void

        init(attach: @escaping (NSWindow) -> Void) {
            self.attach = attach
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { attach(window) }
        }
    }
}
