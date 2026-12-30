import AppKit
import Testing
@testable import TamuCode

@MainActor
@Suite struct WindowColorSpaceTests {
    private func window(showing view: NSView) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        return window
    }

    @Test func aWindowOfTextIsSRGBAndOneWithAViewerHasTheScreensColors() {
        // What a window has when nobody gives it one
        let own = window(showing: NSView()).colorSpace
        let hook = WindowColorSpace.HookView(wide: false)
        let window = window(showing: hook)
        #expect(window.colorSpace == .sRGB)
        hook.wide = true
        #expect(window.colorSpace == own)
        hook.wide = false
        #expect(window.colorSpace == .sRGB)
    }

    /// A window that opens with a photo never is an sRGB one
    @Test func aWindowThatOpensWithAViewerIsLeftAlone() {
        let own = window(showing: NSView()).colorSpace
        #expect(window(showing: WindowColorSpace.HookView(wide: true)).colorSpace == own)
    }
}
