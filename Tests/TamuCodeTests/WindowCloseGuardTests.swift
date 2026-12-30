import AppKit
import Testing
@testable import TamuCode

@MainActor
@Suite struct WindowCloseGuardTests {
    /// Stands for the delegate SwiftUI gives the window
    private final class OtherDelegate: NSObject, NSWindowDelegate {
        var asked = 0

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            asked += 1
            return true
        }

        func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize { NSSize(width: 321, height: 123) }
    }

    @Test func closingIsRefusedAndReportedInstead() {
        var requests = 0
        let closeGuard = WindowCloseGuard { requests += 1 }
        let window = NSWindow()
        let other = OtherDelegate()
        window.delegate = other
        closeGuard.attach(to: window)

        #expect(window.delegate?.windowShouldClose?(window) == false)
        #expect(requests == 1)
        // The delegate that was there is not asked: it would let the window go
        #expect(other.asked == 0)
    }

    @Test func everythingElseReachesTheDelegateThatWasThere() {
        let closeGuard = WindowCloseGuard {}
        let window = NSWindow()
        let other = OtherDelegate()
        window.delegate = other
        closeGuard.attach(to: window)

        let delegate = window.delegate
        #expect(delegate?.responds(to: #selector(NSWindowDelegate.windowWillResize(_:to:))) == true)
        #expect(delegate?.windowWillResize?(window, to: .zero) == NSSize(width: 321, height: 123))
        // Not implemented by either
        #expect(delegate?.responds(to: #selector(NSWindowDelegate.windowDidMiniaturize(_:))) == false)
    }

    @Test func theGuardComesBackAfterTheDelegateWasSetAgain() {
        var requests = 0
        let closeGuard = WindowCloseGuard { requests += 1 }
        let window = NSWindow()
        let first = OtherDelegate(), second = OtherDelegate()
        window.delegate = first
        closeGuard.attach(to: window)

        window.delegate = second
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)

        #expect(window.delegate === closeGuard)
        #expect(window.delegate?.windowShouldClose?(window) == false)
        #expect(requests == 1)
        // What is passed on now goes to the delegate that was set last
        #expect(window.delegate?.windowWillResize?(window, to: .zero) == NSSize(width: 321, height: 123))
        #expect(first.asked == 0 && second.asked == 0)
    }
}
