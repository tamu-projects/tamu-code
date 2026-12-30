import AppKit

/// A window that is moved by the name of its only project. Let go of with the pointer on the title bar of another
/// window, the project goes there, as a tab does that is dropped on it.
///
/// It is the system that moves the window, and the app need not hear of the end of that. So the pointer and its button
/// are asked again and again until the button is up.
@MainActor
final class WindowJoin {
    private let pointer: () -> CGPoint
    private let isHeld: () -> Bool
    private var timer: Timer?
    /// The window whose title bar was under the pointer when the drag began, and has been since. One window can lie right
    /// over the other: moved a little, or only clicked, it is not to go into that.
    private var start: Projects?

    init(pointer: @escaping () -> CGPoint = { NSEvent.mouseLocation },
         isHeld: @escaping () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }) {
        self.pointer = pointer
        self.isHeld = isHeld
    }

    /// The system has begun to move the window. Called again and again during one drag.
    func begin(_ project: Project, in window: Projects) {
        guard timer == nil else { return }
        start = windowBehind(window)
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [self] _ in
            MainActor.assumeIsolated { follow(project, in: window) }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        follow(project, in: window)
    }

    /// Looks where the pointer is now
    func follow(_ project: Project, in window: Projects) {
        let windows = window.windows, presenter = windows?.presenter, behind = windowBehind(window)
        if behind !== start { start = nil }
        // Another project can have been opened in the window while it is held
        let target = start == nil && window.tabs.count == 1 && window.front === project ? behind : nil
        guard !isHeld() else {
            presenter?.setSeeThrough(target != nil, window)
            return
        }
        timer?.invalidate()
        timer = nil
        if let target { windows?.move(project, to: target) }
        // After it is gone from the screen. The first window comes back there (`WindowStage.dismiss`).
        presenter?.setSeeThrough(false, window)
        start = nil
    }

    private func windowBehind(_ window: Projects) -> Projects? {
        window.windows?.presenter?.window(withTitleBarAt: pointer(), behind: window)
    }
}
