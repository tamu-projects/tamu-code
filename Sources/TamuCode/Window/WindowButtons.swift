import AppKit

/// Puts the window's three buttons in the middle of the window's first row, which is higher than the system's title
/// bar: there they would be nearer to the window's edge than what lies beside them.
///
/// (A toolbar with nothing in it makes the title bar this high by itself. But a toolbar takes about 3 MB, whatever is
/// in it: `docs/measurements.md`.)
///
/// The system lays the buttons out again and again, at every change of the window's size and title. This view lies in
/// the title bar with them and is laid out after it, in the same pass: they are never drawn in the other place. Moving
/// them back as soon as they are moved did not do: the last one was put back once more after that.
@MainActor
final class WindowButtons: NSView {
    private let buttons: [NSButton]
    /// How far each is from the first
    private let offsets: [CGFloat]
    private var observers: [NSObjectProtocol] = []

    /// Once for each window. Nothing is done where the buttons are in another place than expected.
    static func place(in window: NSWindow) {
        let kinds = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
        let buttons = kinds.compactMap { window.standardWindowButton($0) }
        guard window.styleMask.contains(.fullSizeContentView), buttons.count == kinds.count, let bar = buttons[0].superview,
              buttons.allSatisfy({ $0.superview === bar }), !bar.subviews.contains(where: { $0 is WindowButtons }) else { return }
        bar.addSubview(WindowButtons(buttons), positioned: .below, relativeTo: nil)
    }

    private init(_ buttons: [NSButton]) {
        self.buttons = buttons
        offsets = buttons.map { $0.frame.minX - buttons[0].frame.minX }
        super.init(frame: .zero)
        observers = buttons.map { button in
            button.postsFrameChangedNotifications = true
            return NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: button,
                                                          queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.needsLayout = true }
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    isolated deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    override func layout() {
        super.layout()
        guard let bar = superview else { return }
        for (button, offset) in zip(buttons, offsets) {
            // Measured from the top: the bar is lower than the row, and not flipped
            let origin = CGPoint(x: Theme.Metrics.windowButtonsLeading + offset,
                                 y: bar.bounds.maxY - (Theme.Metrics.titleBarHeight + button.frame.height) / 2)
            if button.frame.origin != origin { button.setFrameOrigin(origin) }
        }
    }
}
