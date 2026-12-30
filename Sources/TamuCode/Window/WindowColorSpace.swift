import AppKit
import SwiftUI

/// Gives the window the color space for what it shows: sRGB while that is only text and the app's own views,
/// the screen's own while a viewer is on screen.
///
/// On a screen that shows more colors than sRGB has, AppKit keeps what a view draws in color with 16 bits for
/// each component. In an sRGB window it takes 8, and the editor's text half the memory: about 9 MB less in a
/// window of 1189 x 783 (`docs/measurements.md`). The colors the app itself draws with are all sRGB, so
/// nothing is lost. A photo or a PDF can have others: they would come out duller, so while one is shown the
/// window has the screen's color space.
struct WindowColorSpace: NSViewRepresentable {
    /// A viewer is on screen
    let wide: Bool

    func makeNSView(context: Context) -> HookView { HookView(wide: wide) }

    func updateNSView(_ view: HookView, context: Context) { view.wide = wide }

    final class HookView: NSView {
        var wide: Bool { didSet { if wide != oldValue { apply() } } }

        init(wide: Bool) {
            self.wide = wide
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        /// Before the window draws for the first time: what is drawn already keeps its format
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        /// Without one of its own the window takes the color space of the screen it is on
        private func apply() { window?.colorSpace = wide ? nil : .sRGB }
    }
}
